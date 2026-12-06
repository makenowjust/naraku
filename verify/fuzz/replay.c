/**
 * Runs a fuzz target on the inputs given, without libFuzzer: the corpus as a
 * check of regressions, with any C compiler (and any checker of memory
 * safety).
 *
 * Usage: <target> FILE_OR_DIRECTORY...
 *
 * Each file (and each file of a directory) is one input. A failed check
 * aborts with the name of the input.
 */

// For opendir, readdir, stat and pwrite.
#define _POSIX_C_SOURCE 200809L

#include "fuzz_support.h"

#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static size_t run_count;
static const char* current_path;

// The input that the target runs, for the watchdog of the memory of the tests
// (`rake verify:fuzz:replay`, rakelib/memory_watchdog.rb): with
// NARAKU_TEST_RUNNING_DIR, its path is the first line of the file of the
// process there, which the watchdog names when it kills the replay.
static int running_fd = -1;

static void open_running_file(void) {
  const char* dir = getenv("NARAKU_TEST_RUNNING_DIR");
  char path[4096];
  int n = dir != NULL ? snprintf(path, sizeof(path), "%s/%ld", dir, (long)getpid()) : -1;
  if (n > 0 && (size_t)n < sizeof(path)) {
    running_fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  }
}

static void note_running(const char* path) {
  if (running_fd >= 0) {
    // Over the path before: the newline ends the path.
    size_t len = strlen(path);
    if (pwrite(running_fd, path, len, 0) == (ssize_t)len) {
      ssize_t ignored = pwrite(running_fd, "\n", 1, (off_t)len);
      (void)ignored;
    }
  }
}

// A crash out of the checks (e.g. a segmentation fault) names the input too.
static void on_signal(int sig) {
  static const char prefix[] = "fuzz: a signal in the input ";
  ssize_t ignored = write(2, prefix, sizeof(prefix) - 1);
  if (current_path != NULL) {
    ignored = write(2, current_path, strlen(current_path));
  }
  ignored = write(2, "\n", 1);
  (void)ignored;
  signal(sig, SIG_DFL);
  raise(sig);
}

static void run_file(const char* path) {
  FILE* f = fopen(path, "rb");
  if (f == NULL) {
    fprintf(stderr, "cannot open %s\n", path);
    exit(1);
  }
  size_t cap = 4096;
  size_t size = 0;
  uint8_t* bytes = test_xmalloc(cap);
  size_t got;
  while ((got = fread(bytes + size, 1, cap - size, f)) > 0) {
    size += got;
    if (size == cap) {
      cap *= 2;
      bytes = test_xrealloc(bytes, cap);
    }
  }
  fclose(f);
  // In an allocation of its exact size, as libFuzzer gives it.
  uint8_t* exact = test_xmalloc(size);
  memcpy(exact, bytes, size);
  free(bytes);
  current_path = path;
  note_running(path);
  fuzz_set_input_name(path);
  LLVMFuzzerTestOneInput(exact, size);
  free(exact);
  run_count++;
}

static int compare_names(const void* a, const void* b) {
  return strcmp(*(char* const*)a, *(char* const*)b);
}

static void run_path(const char* path) {
  struct stat st;
  if (stat(path, &st) != 0) {
    fprintf(stderr, "cannot read %s\n", path);
    exit(1);
  }
  if (!S_ISDIR(st.st_mode)) {
    run_file(path);
    return;
  }
  DIR* dir = opendir(path);
  if (dir == NULL) {
    fprintf(stderr, "cannot open %s\n", path);
    exit(1);
  }
  char** names = NULL;
  size_t count = 0;
  size_t cap = 0;
  struct dirent* e;
  while ((e = readdir(dir)) != NULL) {
    if (e->d_name[0] == '.') {
      continue;
    }
    if (count == cap) {
      cap = cap == 0 ? 256 : cap * 2;
      names = test_xrealloc(names, cap * sizeof(char*));
    }
    size_t len = strlen(path) + 1 + strlen(e->d_name) + 1;
    names[count] = test_xmalloc(len);
    snprintf(names[count], len, "%s/%s", path, e->d_name);
    count++;
  }
  closedir(dir);
  qsort(names, count, sizeof(char*), compare_names);
  for (size_t i = 0; i < count; i++) {
    run_path(names[i]);
    free(names[i]);
  }
  free(names);
}

int main(int argc, char** argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: %s FILE_OR_DIRECTORY...\n", argv[0]);
    return 2;
  }
  signal(SIGSEGV, on_signal);
  signal(SIGBUS, on_signal);
  signal(SIGILL, on_signal);
  signal(SIGFPE, on_signal);
  open_running_file();
  for (int i = 1; i < argc; i++) {
    run_path(argv[i]);
  }
  printf("%s: %zu inputs\n", argv[0], run_count);
  return 0;
}
