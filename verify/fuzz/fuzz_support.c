#include "fuzz_support.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// The oracles of the tests in C take their amount of work from the depth of
// the run of the tests; a target checks one input at a time.
test_depth_t test_depth(void) {
  return TEST_DEPTH_SAMPLE;
}

size_t test_by_depth(size_t sample, size_t full, size_t exhaustive) {
  (void)full;
  (void)exhaustive;
  return sample;
}

uint8_t* fuzz_copy(const uint8_t* p, size_t n, size_t offset) {
  uint8_t* block = test_xmalloc(offset + n);
  if (n > 0) {
    memcpy(block + offset, p, n);
  }
  return block + offset;
}

void fuzz_free_copy(uint8_t* copy, size_t offset) {
  free(copy - offset);
}

charset_unit_t fuzz_charset_unit(const test_encoding_t* te, nk_charset_mode_t m) {
  charset_unit_t unit;
  memset(&unit, 0, sizeof(unit));
  snprintf(unit.name, sizeof(unit.name), "%s/%s", te->name, m == NK_CHARSET_COMPAT ? "compat" : "consistent");
  unit.encoding = te->encoding;
  unit.mode = m;
  unit.first_of_charset = true;
  return unit;
}

static const char* input_name;

void fuzz_set_input_name(const char* name) {
  input_name = name;
}

static void print_input_name(void) {
  if (input_name != NULL) {
    fprintf(stderr, "fuzz: in the input %s\n", input_name);
  }
}

void fuzz_begin(void) {
  test_reset_failures();
}

void fuzz_fail(const char* fmt, ...) {
  va_list args;
  va_start(args, fmt);
  fprintf(stderr, "fuzz: ");
  vfprintf(stderr, fmt, args);
  fputc('\n', stderr);
  va_end(args);
  print_input_name();
  abort();
}

void fuzz_end(const char* what) {
  size_t failures = test_failure_count();
  if (failures > 0) {
    fprintf(stderr, "fuzz: %zu failed checks (%s)\n", failures, what);
    print_input_name();
    abort();
  }
}
