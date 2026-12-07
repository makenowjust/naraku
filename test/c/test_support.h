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

#include <naraku/encoding.h>
#include <naraku_prism.h>
#include <naraku/scheme.h>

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

/** The value of a check (a check whose value is not used is then not an expression without an effect). */
static inline bool test_check_value(bool passed) {
  return passed;
}

/**
 * Checks `cond`; on failure, prints the expression and the message (a printf
 * format and its arguments) and continues. Evaluates to `cond`.
 */
#define CHECK(cond, ...) test_check_value((cond) ? true : (test_fail(__FILE__, __LINE__, #cond, __VA_ARGS__), false))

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

/** How much a run checks. */
typedef enum {
  /** The default: a sample of the codes of each charset, and few random inputs. */
  TEST_DEPTH_SAMPLE,
  /** `--full`: every code of each charset (once per charset), and more random inputs. */
  TEST_DEPTH_FULL,
  /** `--exhaustive`: every code of every charset with every scheme, and ten times the random inputs of `--full`. */
  TEST_DEPTH_EXHAUSTIVE,
} test_depth_t;

test_depth_t test_depth(void);

/** The value for the depth of the run: `sample`, `full` or `exhaustive`. */
size_t test_by_depth(size_t sample, size_t full, size_t exhaustive);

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
void prop_names_register(test_add_fn_t add);
void char_names_register(test_add_fn_t add);
void string_props_invariants_register(test_add_fn_t add);
void grapheme_invariants_register(test_add_fn_t add);
void normalization_invariants_register(test_add_fn_t add);
void error_messages_register(test_add_fn_t add);
void limits_register(test_add_fn_t add);
void match_options_register(test_add_fn_t add);
void engine_bytes_register(test_add_fn_t add);
void engine_checks_register(test_add_fn_t add);
void engine_settings_register(test_add_fn_t add);
void engine_memo_register(test_add_fn_t add);
void engine_insns_register(test_add_fn_t add);
void engine_dfa_first_register(test_add_fn_t add);
void compiler_sets_register(test_add_fn_t add);
void compiler_maps_register(test_add_fn_t add);
void compiler_stages_register(test_add_fn_t add);
void arena_marks_register(test_add_fn_t add);
void arena_free_lists_register(test_add_fn_t add);

/**
 * Checks that the functions of the grapheme clusters agree on `p[0..n)`
 * (grapheme_invariants.c). Returns NULL, or a description of the first
 * disagreement (valid until the next call).
 */
const char*
test_grapheme_disagreement(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n, uint64_t seed);

/**
 * Checks that the grapheme clusters of `p[0..n)` are the clusters of the
 * characters of Unicode of its units (grapheme_invariants.c), with CHECK.
 */
void test_check_grapheme_characters(
  const char* name,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n
);

/**
 * Checks the functions of the scheme on the bytes `b[0..n)` (scheme_invariants.c),
 * with CHECK: the steps of `nk_scheme_next` and the encoding of their codes,
 * the inline variants, `count`, `offset_of`, `scan`, `invalid_span` at each
 * step, and `char_head` (also cached and inline) at every position.
 */
void test_check_scheme_sequence(nk_scheme_t s, const uint8_t* b, size_t n);

/** Checks the name of a property `name[0..len)` against the sorted names (prop_names.c), with CHECK. */
void test_check_prop_name(const uint8_t* name, size_t len);

/**
 * Checks the lookup of the name of a character `name[0..n)` in UTF-8 against
 * the sorted keys of the names (char_names.c), with CHECK. `n` is less than
 * 320 (a longer name is taken as no name).
 */
void test_check_char_name(const char* name, size_t n);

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

/** An encoding of Naraku and the encoding for prism of the same name (`naraku_prism.h`). */
typedef struct {
  const char* name;
  const nk_encoding_t* encoding;
  const nk_prism_encoding_t* prism;
} test_prism_pair_t;

extern const test_prism_pair_t test_prism_pairs[];
extern const size_t test_prism_pair_count;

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

/**
 * The checks of the charset of `unit` on one code (charset_invariants.c and
 * case_map_invariants.c), with CHECK, for the valid codes of the scheme:
 *
 * - `test_check_prop_codes`: how the charset has `char_prop`, its ranges, and
 *   `nk_encoding_has` on `codes[0..count)` against them (`cache` derives the
 *   derived ranges).
 * - `test_check_fold_code`: the case folding of the code with `flags` (its
 *   codes are valid and fold to themselves; `unfold` of them has the code, and
 *   each of its items folds to them). Returns whether the code folds to others.
 * - `test_check_case_map_code`: the case mapping of the code by every
 *   operation and locale, and of the text of the code alone.
 * - `test_check_constant_start_code`: whether the code begins a constant name,
 *   by the rule. Returns false on a failure.
 * - `test_check_case_map_text`: the case mapping of the text `src[0..n)` by
 *   `op` and `locale` (also an invalid one): at once, in pieces into outputs
 *   of random sizes chosen by `seed`, and as the mappings of its codes.
 */
void test_check_prop_codes(
  const charset_unit_t* unit,
  nk_char_prop_t char_prop,
  const uint32_t* codes,
  size_t count,
  nk_encoding_cache_t* cache
);
bool test_check_fold_code(const charset_unit_t* unit, nk_case_fold_t case_fold, uint32_t code);
void test_check_case_map_code(const charset_unit_t* unit, uint32_t code);
bool test_check_constant_start_code(const charset_unit_t* unit, uint32_t code);
void test_check_case_map_text(
  const charset_unit_t* unit,
  nk_case_map_op_t op,
  nk_case_map_locale_t locale,
  const uint8_t* src,
  size_t n,
  uint64_t seed
);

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

// ============================================================================
//
// The Unicode normalization (normalization_invariants.c)
//
// ============================================================================

/**
 * Checks the invariants of the Unicode normalization on `p[0..n)` in the form
 * `form` (normalization_invariants.c). Returns NULL, or a description of the
 * first disagreement (valid until the next call). `seed` chooses the sizes of
 * the outputs of the normalization continued over calls.
 */
const char* test_normalization_disagreement(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* p,
  size_t n,
  uint64_t seed
);

/**
 * The text of the Unicode characters `codes[0..len)` in the encoding: the
 * code points of an encoding of Unicode codes, or the (smallest) codes of the
 * characters in the consistent charset. Returns false if a character has no
 * code.
 */
bool test_unicode_to_text(const nk_encoding_t* enc, const uint32_t* codes, size_t len, test_buf_t* out);

/**
 * Writes the Unicode characters of the text `p[0..n)` in the encoding in the
 * mode `m` (the codes of Unicode as themselves, but in the consistent mode of
 * a mapped charset; the other codes by the consistent charset) to
 * `out[0..cap)`, and returns their number (which may be larger than `cap`). An
 * invalid unit or a code without a character is `INK_CHARSET_UNMAPPED`
 * (UINT32_MAX).
 */
size_t test_text_to_unicode(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  uint32_t* out,
  size_t cap
);

/** For the runner: frees the tables of test_unicode_to_text. */
void test_free_normalization_tables(void);

// ============================================================================
//
// The parser
//
// ============================================================================

/** The number of the bits of the options of `test_parser_options`. */
#define TEST_PARSER_OPTION_BITS 15

/**
 * The options of the parser from `bits` (the low `TEST_PARSER_OPTION_BITS`
 * bits; parser_invariants.c): the flags of the modes and the switches, and
 * small limits (to reach their errors).
 */
nk_parser_options_t test_parser_options(uint32_t bits);

/**
 * A random pattern of the encoding into `buf` (parser_invariants.c): the
 * fragments of the syntax, characters of the encoding and random bytes.
 */
void test_random_parser_pattern(const nk_encoding_t* enc, test_rng_t* rng, test_buf_t* buf);

/**
 * Checks the parser on the pattern `pattern[0..n)` (parser_invariants.c), with
 * CHECK: parsing and the stage after it end with success or with an error of
 * the pattern or of a limit, at a place within the pattern, and the warnings
 * are within the pattern. Returns whether the pattern is parsed.
 */
bool test_check_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options);

/**
 * Checks the light parser (`nk_prism_parse_regexp`) against the parser and the
 * resolution of the references on the pattern `pattern[0..n)`
 * (parser_invariants.c), with CHECK: the same error at the same place, the
 * same warnings and the same table of the captures; reading on after the
 * errors, the first error is the same, and the others are within the
 * pattern and of the pattern or a limit. Returns whether they are compared
 * (not when the encoding has no encoding for prism, or the tree is too large
 * for the arena).
 */
bool test_check_light_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options);

#endif  // NARAKU_TEST_SUPPORT_H
