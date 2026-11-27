/**
 * @file test_support.h
 *
 * The support of the tests in C: checks that report and continue, a
 * deterministic random generator, the encodings under test, and the valid
 * codes of each scheme.
 *
 * The tests in C call the core of Naraku (`include/`, `src/`) directly, without
 * Ruby, so that they run on any C99 compiler and with any checker of memory
 * safety (AddressSanitizer, a memory-safe implementation of C, a fuzzer).
 */

#ifndef NARAKU_TEST_SUPPORT_H
#define NARAKU_TEST_SUPPORT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <naraku_encoding.h>
#include <naraku_scheme.h>

// ============================================================================
//
// Checks
//
// ============================================================================

#if defined(__GNUC__) || defined(__clang__)
#define TEST_PRINTF_LIKE(fmt_index, args_index) __attribute__((format(printf, fmt_index, args_index)))
#else
#define TEST_PRINTF_LIKE(fmt_index, args_index)
#endif

/** Records a failed check and prints it (only the first few of a test). */
void test_fail(const char* file, int line, const char* expr, const char* fmt, ...) TEST_PRINTF_LIKE(4, 5);

/** The number of the failed checks of the running test. */
size_t test_failure_count(void);

/**
 * Checks `cond`; on failure, prints the expression and the message (a printf
 * format and its arguments) and continues. Evaluates to `cond`.
 */
#define CHECK(cond, ...) ((cond) ? true : (test_fail(__FILE__, __LINE__, #cond, __VA_ARGS__), false))

/** Checks that two unsigned integers are equal, printing both on failure. */
#define CHECK_EQ(actual, expected, ...) \
  check_eq_impl(__FILE__, __LINE__, #actual " == " #expected, (uint64_t)(actual), (uint64_t)(expected), __VA_ARGS__)

bool check_eq_impl(
  const char* file,
  int line,
  const char* expr,
  uint64_t actual,
  uint64_t expected,
  const char* fmt,
  ...
) TEST_PRINTF_LIKE(6, 7);

/**
 * Formats bytes as hexadecimal for messages. The result is valid until the
 * eighth next call (it uses a ring of static buffers).
 */
const char* test_hex(const uint8_t* p, size_t n);

/** Whether the run is the full one (`--full`): more random inputs and all codes. */
bool test_full_run(void);

// ============================================================================
//
// Test cases
//
// ============================================================================

/**
 * A test case. A group of tests registers its cases with a function that
 * calls `add` for each case (a case may take an argument, e.g. an encoding).
 */
typedef void (*test_case_fn_t)(const void* arg);
typedef void (*test_add_fn_t)(const char* name, test_case_fn_t fn, const void* arg);

void scheme_invariants_register(test_add_fn_t add);
void charset_invariants_register(test_add_fn_t add);
void case_map_invariants_register(test_add_fn_t add);
void parser_invariants_register(test_add_fn_t add);
void word_paths_register(test_add_fn_t add);

/** The test charset of the linear ranges (`linear-test` in the case files). */
const nk_encoding_t* test_linear_encoding(void);

/** For the runner: registers a test for every case file (the `.txt` files of `test/cases`). */
void case_files_register(test_add_fn_t add);
void case_files_free(void);

/** For the runner: prints every failure (`--all-failures`), not only the first 20 of a test. */
void test_print_all_failures(void);

/** For the runner: clears the failures before a test. */
void test_reset_failures(void);

/** For the runner: frees the cached valid codes at the end. */
void test_free_valid_codes(void);

// ============================================================================
//
// Random numbers (deterministic, the same on every platform)
//
// ============================================================================

typedef struct {
  uint64_t state;
} test_rng_t;

static inline test_rng_t test_rng_new(uint64_t seed) {
  test_rng_t rng = {seed};
  return rng;
}

/** SplitMix64. */
static inline uint64_t test_rng_next(test_rng_t* rng) {
  uint64_t z = (rng->state += 0x9E3779B97F4A7C15ULL);
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
  return z ^ (z >> 31);
}

/** A number in `0..bound - 1` (`bound` >= 1). */
static inline uint32_t test_rng_below(test_rng_t* rng, uint32_t bound) {
  return (uint32_t)(test_rng_next(rng) % bound);
}

/** A number in `lo..hi` (inclusive). */
static inline uint32_t test_rng_range(test_rng_t* rng, uint32_t lo, uint32_t hi) {
  return lo + test_rng_below(rng, hi - lo + 1);
}

// ============================================================================
//
// Encodings and schemes
//
// ============================================================================

typedef struct {
  const char* name;
  const nk_encoding_t* encoding;
} test_encoding_t;

/** All the encodings defined by Naraku. */
extern const test_encoding_t test_encodings[];
extern const size_t test_encoding_count;

/** The name of a scheme (e.g. "utf_8"). */
const char* test_scheme_name(nk_scheme_t s);

/** An encoding of the scheme `s` without charsets (for the tests of schemes). */
const nk_encoding_t* test_scheme_only_encoding(nk_scheme_t s);

/** An encoding of Naraku and the one with only its compat charset (`naraku_compat_only_encodings.h`). */
typedef struct {
  const nk_encoding_t* encoding;
  const nk_encoding_t* compat_only;
} test_compat_only_pair_t;

extern const test_compat_only_pair_t test_compat_only_pairs[];
extern const size_t test_compat_only_pair_count;

/** The encoding with only the compat charset of `enc`, or NULL. */
const nk_encoding_t* test_compat_only_encoding(const nk_encoding_t* enc);

/**
 * The valid codes of a scheme, sorted, with the length of each in bytes.
 * Computed once per scheme (by walking the byte sequences that the scheme
 * reads as valid characters, or by encoding every code point for the schemes
 * of Unicode code points) and kept until the end of the program.
 */
typedef struct {
  size_t count;
  const uint32_t* codes;
} test_codes_t;

const test_codes_t* test_valid_codes(nk_scheme_t s);

/**
 * A charset of an encoding with the scheme of the encoding. A charset used by
 * several encodings of the same scheme is one unit; one used by encodings of
 * several schemes (the Unicode charset) is a unit per scheme, and
 * `first_of_charset` is true only for the first.
 */
typedef struct {
  char name[96];
  const nk_encoding_t* encoding;
  nk_charset_mode_t mode;
  bool first_of_charset;
} charset_unit_t;

/** The charsets of all the encodings, as units. */
size_t test_charset_units(const charset_unit_t** out_units);

/** The number of the codes in `codes` below `code`. */
size_t test_codes_lower_bound(const test_codes_t* codes, uint32_t code);

/** Whether `code` is in `codes` (binary search). */
bool test_codes_contain(const test_codes_t* codes, uint32_t code);

/** Encodes a valid code; returns its length (0 if the code is not valid). */
size_t test_encode(nk_scheme_t s, uint32_t code, uint8_t* buf, size_t cap);

// ============================================================================
//
// Growable buffers
//
// ============================================================================

typedef struct {
  uint8_t* bytes;
  size_t len;
  size_t cap;
} test_buf_t;

void test_buf_reserve(test_buf_t* buf, size_t extra);
void test_buf_append(test_buf_t* buf, const uint8_t* p, size_t n);
void test_buf_free(test_buf_t* buf);

/** Allocates or aborts. */
void* test_xmalloc(size_t size);
void* test_xcalloc(size_t count, size_t size);
void* test_xrealloc(void* p, size_t size);

#endif  // NARAKU_TEST_SUPPORT_H
