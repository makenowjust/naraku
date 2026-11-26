/**
 * The runner of the tests in C.
 *
 * Usage: naraku_test [--full] [--all-failures] [--list] [--cases DIR] [--emit] [PATTERN...]
 *
 * Runs the test cases whose names contain one of the patterns (all without
 * patterns), prints the result and the time of each, and exits with 1 if a
 * check failed. `--full` runs with more random inputs and checks every code
 * where the default run takes a sample. `--all-failures` prints every failed
 * check (by default, the first 20 of each test).
 *
 * The case files of expected values (the `.txt` files of `test/cases`, or of `--cases DIR`) are
 * the tests `cases/<topic>`. `--emit` runs only them and prints every claim
 * with the results that Naraku gives, in the form of the case files.
 */

// For clock_gettime.
#define _POSIX_C_SOURCE 200809L

#include "case_file.h"
#include "test_support.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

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

static bool full_run;

bool test_full_run(void) {
  return full_run;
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

int main(int argc, char** argv) {
  bool list_only = false;
  bool emit = false;
  char** patterns = test_xmalloc((size_t)argc * sizeof(char*));
  int pattern_count = 0;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--full") == 0) {
      full_run = true;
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
  case_files_register(add_case);
  case_set_emit(emit);

  size_t ran = 0;
  size_t failed = 0;
  double started = now_seconds();
  for (size_t i = 0; i < case_count; i++) {
    if (!selected(cases[i].name, patterns, pattern_count) || (emit && strncmp(cases[i].name, "cases/", 6) != 0)) {
      continue;
    }
    if (list_only) {
      printf("%s\n", cases[i].name);
      continue;
    }
    test_reset_failures();
    double t0 = now_seconds();
    cases[i].fn(cases[i].arg);
    double elapsed = now_seconds() - t0;
    if (emit) {
      failed += test_failure_count() > 0;
      continue;
    }
    ran++;
    size_t n = test_failure_count();
    if (n == 0) {
      printf("ok   %-60s %8.3fs\n", cases[i].name, elapsed);
    } else {
      failed++;
      printf("FAIL %-60s %8.3fs  (%zu failed checks)\n", cases[i].name, elapsed, n);
    }
    fflush(stdout);
  }
  if (!list_only && !emit) {
    size_t claims;
    size_t checks;
    case_counts(&claims, &checks);
    printf("\n%zu tests, %zu failed, %.3fs%s\n", ran, failed, now_seconds() - started, full_run ? " (full)" : "");
    if (claims > 0) {
      printf("the case files: %zu claims, %zu compared values\n", claims, checks);
    }
  }

  for (size_t i = 0; i < case_count; i++) {
    free(cases[i].name);
  }
  free(cases);
  free(patterns);
  test_free_valid_codes();
  case_files_free();
  return failed == 0 ? 0 : 1;
}
