/**
 * The runner of the tests in C.
 *
 * Usage: naraku_test [--full | --exhaustive] [-j N] [--all-failures] [--list] [--cases DIR] [--emit] [PATTERN...]
 *
 * Runs the test cases whose names contain one of the patterns (all without
 * patterns), prints the result and the time of each, and exits with 1 if a
 * check failed.
 *
 * How much is checked (`test_depth`): by default, a sample of the codes of
 * each charset and few random inputs (some seconds); `--full` checks every
 * code of each charset (once per charset) with more random inputs;
 * `--exhaustive` checks every code of every charset with every scheme, with
 * ten times the random inputs of `--full`.
 *
 * The tests run in `-j N` worker processes (by default, one per processor;
 * `-j 1` runs them in this process). The output of a test (its failed checks,
 * and the report of a checker of memory safety when the test crashes) is
 * printed with its result, in the order of the tests.
 * `--all-failures` prints every failed check (by default, the first 20 of
 * each test).
 *
 * The case files of expected values (the `.txt` files of `test/cases`, or of `--cases DIR`) are
 * the tests `cases/<topic>`. `--emit` runs only them, in this process, and
 * prints every claim with the results that Naraku gives, in the form of the
 * case files.
 */

// For clock_gettime, fork, pipe, poll, pread, pwrite and ftruncate.
#define _POSIX_C_SOURCE 200809L
// For _SC_NPROCESSORS_ONLN on macOS.
#define _DARWIN_C_SOURCE

#include "case_file.h"
#include "test_support.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

typedef struct {
  char* name;
  test_case_fn_t fn;
  const void* arg;
} test_case_t;

static test_case_t* cases;
static size_t case_count;
static size_t case_cap;

static void add_case(const char* name, test_case_fn_t fn, const void* arg) {
  if (case_count == case_cap) {
    case_cap = case_cap == 0 ? 64 : case_cap * 2;
    cases = test_xrealloc(cases, case_cap * sizeof(test_case_t));
  }
  size_t len = strlen(name);
  char* copy = test_xmalloc(len + 1);
  memcpy(copy, name, len + 1);
  cases[case_count++] = (test_case_t){copy, fn, arg};
}

static test_depth_t depth = TEST_DEPTH_SAMPLE;

test_depth_t test_depth(void) {
  return depth;
}

size_t test_by_depth(size_t sample, size_t full, size_t exhaustive) {
  switch (depth) {
    case TEST_DEPTH_SAMPLE:
      return sample;
    case TEST_DEPTH_FULL:
      return full;
    case TEST_DEPTH_EXHAUSTIVE:
      return exhaustive;
  }
  return sample;
}

static double now_seconds(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return (double)clock() / CLOCKS_PER_SEC;
  }
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static bool selected(const char* name, char** patterns, int pattern_count) {
  if (pattern_count == 0) {
    return true;
  }
  for (int i = 0; i < pattern_count; i++) {
    if (strstr(name, patterns[i]) != NULL) {
      return true;
    }
  }
  return false;
}

// ============================================================================
//
// Results
//
// ============================================================================

// The result of a test, as a worker sends it (the workers are copies of this
// program, so the record goes through a pipe as it is).
typedef struct {
  size_t index;  // in `selected_cases`
  size_t failures;
  double elapsed;
  size_t claims;  // the claims and the compared values of the case files
  size_t checks;
} result_record_t;

typedef struct {
  bool done;
  result_record_t record;
  int crash_status;  // the status of the worker that died in the test (0 when it did not)
  char* output;      // what the test printed (NULL for nothing)
  size_t output_len;
} result_t;

static size_t* selected_cases;
static size_t selected_count;
static result_t* results;
static size_t next_to_print;
static size_t failed_count;

static void print_results_in_order(void) {
  while (next_to_print < selected_count && results[next_to_print].done) {
    result_t* r = &results[next_to_print];
    const char* name = cases[selected_cases[next_to_print]].name;
    if (r->output_len > 0) {
      fwrite(r->output, 1, r->output_len, stdout);
    }
    if (r->crash_status != 0) {
      failed_count++;
      if (WIFSIGNALED(r->crash_status)) {
        printf("CRASH %-59s (signal %d)\n", name, WTERMSIG(r->crash_status));
      } else {
        printf("CRASH %-59s (exit %d)\n", name, WIFEXITED(r->crash_status) ? WEXITSTATUS(r->crash_status) : -1);
      }
    } else if (r->record.failures == 0) {
      printf("ok   %-60s %8.3fs\n", name, r->record.elapsed);
    } else {
      failed_count++;
      printf("FAIL %-60s %8.3fs  (%zu failed checks)\n", name, r->record.elapsed, r->record.failures);
    }
    fflush(stdout);
    free(r->output);
    r->output = NULL;
    next_to_print++;
  }
}

// The test that the process runs, for the watchdog of the memory of the tests
// (`rake test:c`, rakelib/memory_watchdog.rb): with NARAKU_TEST_RUNNING_DIR,
// its name is the first line of the file of the process there, which the
// watchdog names when it kills the tests.
static void note_running(const char* name) {
  static pid_t owner = 0;
  static int fd = -1;
  pid_t pid = getpid();
  if (pid != owner) {
    // A worker writes to a file of its own, not to the one of the runner.
    if (fd >= 0) {
      close(fd);
      fd = -1;
    }
    owner = pid;
    const char* dir = getenv("NARAKU_TEST_RUNNING_DIR");
    char path[4096];
    int n = dir != NULL ? snprintf(path, sizeof(path), "%s/%ld", dir, (long)pid) : -1;
    if (n > 0 && (size_t)n < sizeof(path)) {
      fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    }
  }
  if (fd >= 0) {
    // Over the name before: the newline ends the name.
    size_t len = strlen(name);
    if (pwrite(fd, name, len, 0) == (ssize_t)len) {
      ssize_t ignored = pwrite(fd, "\n", 1, (off_t)len);
      (void)ignored;
    }
  }
}

static result_record_t run_one(size_t index) {
  size_t claims0;
  size_t checks0;
  case_counts(&claims0, &checks0);
  test_reset_failures();
  const test_case_t* c = &cases[selected_cases[index]];
  note_running(c->name);
  double t0 = now_seconds();
  c->fn(c->arg);
  result_record_t record;
  record.index = index;
  record.elapsed = now_seconds() - t0;
  record.failures = test_failure_count();
  case_counts(&record.claims, &record.checks);
  record.claims -= claims0;
  record.checks -= checks0;
  return record;
}

// ============================================================================
//
// Workers
//
// ============================================================================

// A worker process: it reads the index of a test from `command_fd`, runs it
// with its output (stdout and stderr) appended to `output_fd`, and writes the
// record of the result to `result_fd`. The runner reads the output from the
// file before it gives the next test, and the worker empties the file before
// it runs the next test.
typedef struct {
  pid_t pid;
  int command_fd;
  int result_fd;
  int output_fd;
  FILE* output_file;
  size_t running;  // the index of the running test, or SIZE_MAX
} worker_t;

static bool write_full(int fd, const void* p, size_t n) {
  const char* bytes = p;
  while (n > 0) {
    ssize_t w = write(fd, bytes, n);
    if (w < 0 && errno == EINTR) {
      continue;
    }
    if (w <= 0) {
      return false;
    }
    bytes += w;
    n -= (size_t)w;
  }
  return true;
}

// Reads exactly `n` bytes; false at the end of the input (or on an error).
static bool read_full(int fd, void* p, size_t n) {
  char* bytes = p;
  while (n > 0) {
    ssize_t r = read(fd, bytes, n);
    if (r < 0 && errno == EINTR) {
      continue;
    }
    if (r <= 0) {
      return false;
    }
    bytes += r;
    n -= (size_t)r;
  }
  return true;
}

static void free_all(void);

static void worker_main(int command_fd, int result_fd, int output_fd) {
  if (dup2(output_fd, STDOUT_FILENO) < 0 || dup2(output_fd, STDERR_FILENO) < 0) {
    _exit(2);
  }
  size_t index;
  while (read_full(command_fd, &index, sizeof(index))) {
    if (ftruncate(output_fd, 0) != 0) {
      _exit(2);
    }
    result_record_t record = run_one(index);
    fflush(stdout);
    fflush(stderr);
    if (!write_full(result_fd, &record, sizeof(record))) {
      _exit(2);
    }
  }
  if (ftruncate(output_fd, 0) != 0) {
    _exit(2);
  }
  free_all();
  fflush(stdout);
  exit(0);
}

static void fail_system(const char* what) {
  fprintf(stderr, "naraku_test: %s: %s\n", what, strerror(errno));
  exit(2);
}

static void start_worker(worker_t* w, const worker_t* all, size_t worker_count) {
  int command[2];
  int result[2];
  if (pipe(command) != 0 || pipe(result) != 0) {
    fail_system("pipe");
  }
  FILE* output = tmpfile();
  if (output == NULL) {
    fail_system("tmpfile");
  }
  int output_fd = fileno(output);
  int flags = fcntl(output_fd, F_GETFL);
  if (flags < 0 || fcntl(output_fd, F_SETFL, flags | O_APPEND) != 0) {
    fail_system("fcntl");
  }
  fflush(stdout);
  fflush(stderr);
  pid_t pid = fork();
  if (pid < 0) {
    fail_system("fork");
  }
  if (pid == 0) {
    close(command[1]);
    close(result[0]);
    for (size_t i = 0; i < worker_count; i++) {
      if (&all[i] != w && all[i].pid > 0) {
        close(all[i].command_fd);
        close(all[i].result_fd);
      }
    }
    worker_main(command[0], result[1], output_fd);
  }
  close(command[0]);
  close(result[1]);
  w->pid = pid;
  w->command_fd = command[1];
  w->result_fd = result[0];
  w->output_fd = output_fd;
  w->output_file = output;
  w->running = SIZE_MAX;
}

// Takes what the worker has printed since it began its last test.
static void take_output(const worker_t* w, char** out, size_t* out_len) {
  struct stat st;
  if (fstat(w->output_fd, &st) != 0 || st.st_size <= 0) {
    return;
  }
  size_t size = (size_t)st.st_size;
  char* text = test_xmalloc(size);
  size_t got = 0;
  while (got < size) {
    ssize_t n = pread(w->output_fd, text + got, size - got, (off_t)got);
    if (n < 0 && errno == EINTR) {
      continue;
    }
    if (n <= 0) {
      break;
    }
    got += (size_t)n;
  }
  *out = text;
  *out_len = got;
}

static int wait_worker(worker_t* w) {
  close(w->command_fd);
  close(w->result_fd);
  int status = 0;
  while (waitpid(w->pid, &status, 0) < 0) {
    if (errno != EINTR) {
      status = -1;
      break;
    }
  }
  w->pid = 0;
  return status;
}

static void close_worker_output(worker_t* w) {
  fclose(w->output_file);
  w->output_file = NULL;
}

// Ends a worker that has no test: it exits when its commands end. A worker
// that does not exit cleanly (e.g. a leak checker reports at its end) fails
// the run, with what it printed.
static void stop_worker(worker_t* w) {
  int status = wait_worker(w);
  if (!(WIFEXITED(status) && WEXITSTATUS(status) == 0)) {
    char* text = NULL;
    size_t len = 0;
    take_output(w, &text, &len);
    if (len > 0) {
      fwrite(text, 1, len, stdout);
    }
    free(text);
    printf("a worker ended with the status %d\n", status);
    failed_count++;
  }
  close_worker_output(w);
}

static void give_test(worker_t* w, size_t* next) {
  w->running = (*next)++;
  if (!write_full(w->command_fd, &w->running, sizeof(w->running))) {
    fail_system("write to a worker");
  }
}

static void run_in_workers(size_t jobs, size_t* claims, size_t* checks) {
  // A worker that died does not stop the runner.
  signal(SIGPIPE, SIG_IGN);
  size_t worker_count = jobs < selected_count ? jobs : selected_count;
  worker_t* workers = test_xcalloc(worker_count, sizeof(worker_t));
  struct pollfd* fds = test_xcalloc(worker_count, sizeof(struct pollfd));
  size_t next = 0;
  for (size_t i = 0; i < worker_count; i++) {
    start_worker(&workers[i], workers, worker_count);
    give_test(&workers[i], &next);
  }
  size_t finished = 0;
  while (finished < selected_count) {
    for (size_t i = 0; i < worker_count; i++) {
      fds[i].fd = workers[i].running != SIZE_MAX ? workers[i].result_fd : -1;
      fds[i].events = POLLIN;
      fds[i].revents = 0;
    }
    if (poll(fds, (nfds_t)worker_count, -1) < 0) {
      if (errno == EINTR) {
        continue;
      }
      fail_system("poll");
    }
    for (size_t i = 0; i < worker_count; i++) {
      if (fds[i].fd < 0 || fds[i].revents == 0) {
        continue;
      }
      worker_t* w = &workers[i];
      result_t* r = &results[w->running];
      result_record_t record;
      if (read_full(w->result_fd, &record, sizeof(record)) && record.index == w->running) {
        take_output(w, &r->output, &r->output_len);
        r->record = record;
        *claims += record.claims;
        *checks += record.checks;
      } else {
        // The worker died in the test: what it printed, and a new worker.
        take_output(w, &r->output, &r->output_len);
        int status = wait_worker(w);
        r->crash_status = status != 0 ? status : -1;
        close_worker_output(w);
        if (next < selected_count) {
          start_worker(w, workers, worker_count);
        }
      }
      r->done = true;
      finished++;
      w->running = SIZE_MAX;
      if (w->pid > 0 && next < selected_count) {
        give_test(w, &next);
      }
    }
    print_results_in_order();
  }
  for (size_t i = 0; i < worker_count; i++) {
    if (workers[i].pid > 0) {
      stop_worker(&workers[i]);
    }
  }
  free(fds);
  free(workers);
}

static size_t default_jobs(void) {
#ifdef _SC_NPROCESSORS_ONLN
  long n = sysconf(_SC_NPROCESSORS_ONLN);
  if (n > 0) {
    return (size_t)n;
  }
#endif
  return 1;
}

static size_t parse_jobs(const char* s) {
  long n = strtol(s, NULL, 10);
  return n > 0 ? (size_t)n : 1;
}

// ============================================================================
//
// Main
//
// ============================================================================

static char** patterns;

static void free_all(void) {
  for (size_t i = 0; i < case_count; i++) {
    free(cases[i].name);
  }
  free(cases);
  free(patterns);
  free(selected_cases);
  // The outputs not printed yet (a worker started after others finished has them too).
  for (size_t i = 0; results != NULL && i < selected_count; i++) {
    free(results[i].output);
  }
  free(results);
  test_free_normalization_tables();
  test_free_valid_codes();
  case_files_free();
}

int main(int argc, char** argv) {
  bool list_only = false;
  bool emit = false;
  size_t jobs = default_jobs();
  patterns = test_xmalloc((size_t)argc * sizeof(char*));
  int pattern_count = 0;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--full") == 0) {
      depth = TEST_DEPTH_FULL;
    } else if (strcmp(argv[i], "--exhaustive") == 0) {
      depth = TEST_DEPTH_EXHAUSTIVE;
    } else if (strcmp(argv[i], "-j") == 0 && i + 1 < argc) {
      jobs = parse_jobs(argv[++i]);
    } else if (strncmp(argv[i], "-j", 2) == 0 && argv[i][2] != '\0') {
      jobs = parse_jobs(argv[i] + 2);
    } else if (strcmp(argv[i], "--all-failures") == 0) {
      test_print_all_failures();
    } else if (strcmp(argv[i], "--emit") == 0) {
      emit = true;
    } else if (strcmp(argv[i], "--cases") == 0 && i + 1 < argc) {
      case_set_directory(argv[++i]);
    } else if (strcmp(argv[i], "--list") == 0) {
      list_only = true;
    } else {
      patterns[pattern_count++] = argv[i];
    }
  }

  scheme_invariants_register(add_case);
  charset_invariants_register(add_case);
  case_map_invariants_register(add_case);
  parser_invariants_register(add_case);
  word_paths_register(add_case);
  prop_names_register(add_case);
  char_names_register(add_case);
  string_props_invariants_register(add_case);
  grapheme_invariants_register(add_case);
  normalization_invariants_register(add_case);
  error_messages_register(add_case);
  limits_register(add_case);
  match_options_register(add_case);
  engine_bytes_register(add_case);
  engine_checks_register(add_case);
  engine_settings_register(add_case);
  engine_memo_register(add_case);
  engine_insns_register(add_case);
  engine_dfa_first_register(add_case);
  compiler_sets_register(add_case);
  compiler_maps_register(add_case);
  compiler_stages_register(add_case);
  arena_marks_register(add_case);
  arena_free_lists_register(add_case);
  case_files_register(add_case);
  case_set_emit(emit);

  selected_cases = test_xmalloc((case_count + 1) * sizeof(size_t));
  for (size_t i = 0; i < case_count; i++) {
    if (selected(cases[i].name, patterns, pattern_count) && (!emit || strncmp(cases[i].name, "cases/", 6) == 0)) {
      selected_cases[selected_count++] = i;
    }
  }
  results = test_xcalloc(selected_count + 1, sizeof(result_t));

  if (list_only) {
    for (size_t i = 0; i < selected_count; i++) {
      printf("%s\n", cases[selected_cases[i]].name);
    }
    free_all();
    return 0;
  }

  double started = now_seconds();
  size_t claims = 0;
  size_t checks = 0;
  if (emit) {
    for (size_t i = 0; i < selected_count; i++) {
      failed_count += run_one(i).failures > 0;
    }
  } else if (jobs <= 1 || selected_count <= 1) {
    for (size_t i = 0; i < selected_count; i++) {
      results[i].record = run_one(i);
      results[i].done = true;
      claims += results[i].record.claims;
      checks += results[i].record.checks;
      fflush(stderr);
      print_results_in_order();
    }
  } else {
    run_in_workers(jobs, &claims, &checks);
  }
  if (!emit) {
    static const char* const DEPTH_NOTES[] = {"", " (full)", " (exhaustive)"};
    printf(
      "\n%zu tests, %zu failed, %.3fs%s\n",
      selected_count,
      failed_count,
      now_seconds() - started,
      DEPTH_NOTES[depth]
    );
    if (claims > 0) {
      printf("the case files: %zu claims, %zu compared values\n", claims, checks);
    }
  }

  free_all();
  return failed_count == 0 ? 0 : 1;
}
