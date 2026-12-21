/**
 * @file test_support.h
 *
 * The tests in C call the core of Naraku directly, without Ruby, so that they
 * run on any C99 compiler and any checker of memory safety.
 */

#ifndef NARAKU_TEST_SUPPORT_H
#define NARAKU_TEST_SUPPORT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <naraku/encoding.h>
#include <naraku_prism.h>
#include <naraku/scheme.h>
#include <naraku/syntax.h>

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

void test_fail(const char* file, int line, const char* expr, const char* fmt, ...) TEST_PRINTF_LIKE(4, 5);

size_t test_failure_count(void);

/** Keeps an unused check from being an expression without an effect. */
static inline bool test_check_value(bool passed) {
  return passed;
}

/** Continues on failure; evaluates to `cond`. */
#define CHECK(cond, ...) test_check_value((cond) ? true : (test_fail(__FILE__, __LINE__, #cond, __VA_ARGS__), false))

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

/** The result is valid until the eighth next call. */
const char* test_hex(const uint8_t* p, size_t n);

typedef enum {
  /** A sample of the codes of each charset. */
  TEST_DEPTH_SAMPLE,
  /** `--full`: every code of each charset. */
  TEST_DEPTH_FULL,
  /** `--exhaustive`: every code of every charset with every scheme. */
  TEST_DEPTH_EXHAUSTIVE,
} test_depth_t;

test_depth_t test_depth(void);

size_t test_by_depth(size_t sample, size_t full, size_t exhaustive);

// ============================================================================
//
// Test cases
//
// ============================================================================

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
void engine_api_register(test_add_fn_t add);
void engine_whole_match_only_register(test_add_fn_t add);
void onigmo_api_register(test_add_fn_t add);
void engine_interrupt_points_register(test_add_fn_t add);
void engine_one_pass_register(test_add_fn_t add);
void engine_settings_register(test_add_fn_t add);
void engine_memo_register(test_add_fn_t add);
void engine_insns_register(test_add_fn_t add);
void engine_dfa_first_register(test_add_fn_t add);
void engine_dfa_series_register(test_add_fn_t add);
void engine_program_cache_register(test_add_fn_t add);
void engine_stateless_register(test_add_fn_t add);
void engine_program_size_register(test_add_fn_t add);
void compiler_sets_register(test_add_fn_t add);
void compiler_maps_register(test_add_fn_t add);
void compiler_arena_boundaries_register(test_add_fn_t add);
void arena_marks_register(test_add_fn_t add);
void arena_spare_register(test_add_fn_t add);
void arena_free_lists_register(test_add_fn_t add);

/** NULL, or a description of the first disagreement valid until the next call. */
const char*
test_grapheme_disagreement(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n, uint64_t seed);

void test_check_grapheme_characters(
  const char* name,
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n
);

void test_check_scheme_sequence(nk_scheme_t s, const uint8_t* b, size_t n);

void test_check_prop_name(const uint8_t* name, size_t len);

/** `n` is less than 320. */
void test_check_char_name(const char* name, size_t n);

const nk_encoding_t* test_linear_encoding(void);

void case_files_register(test_add_fn_t add);
void case_files_free(void);

/** Not only the first 20 of a test. */
void test_print_all_failures(void);

void test_reset_failures(void);

void test_free_valid_codes(void);

// ============================================================================
//
// Random numbers, the same on every platform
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

/** `bound` >= 1. */
static inline uint32_t test_rng_below(test_rng_t* rng, uint32_t bound) {
  return (uint32_t)(test_rng_next(rng) % bound);
}

/** Inclusive. */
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

extern const test_encoding_t test_encodings[];
extern const size_t test_encoding_count;

const char* test_scheme_name(nk_scheme_t s);

typedef struct {
  const char* name;
  const nk_encoding_t* encoding;
  const nk_prism_encoding_t* prism;
} test_prism_pair_t;

extern const test_prism_pair_t test_prism_pairs[];
extern const size_t test_prism_pair_count;

/** `nk_prism_parse_regexp` in the encoding for prism of `enc`, or in one of its scheme. */
nk_parse_light_result_t test_prism_parse_regexp(
  const nk_encoding_t* enc,
  const uint8_t* pattern,
  size_t n,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding
);

/** The encoding of Naraku that `encoding` of the light parser stands for, given `given`. */
const nk_encoding_t* test_light_encoding(nk_parse_light_encoding_t encoding, const nk_encoding_t* given);

/** Sorted, kept until the end of the program. */
typedef struct {
  size_t count;
  const uint32_t* codes;
} test_codes_t;

const test_codes_t* test_valid_codes(nk_scheme_t s);

/** A charset of several schemes is a unit per scheme; `first_of_charset` marks the first. */
typedef struct {
  char name[96];
  const nk_encoding_t* encoding;
  nk_charset_mode_t mode;
  bool first_of_charset;
} charset_unit_t;

size_t test_charset_units(const charset_unit_t** out_units);

/**
 * `test_check_fold_code` returns whether the code folds to others, and
 * `test_check_constant_start_code` returns false on a failure.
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

size_t test_codes_lower_bound(const test_codes_t* codes, uint32_t code);

bool test_codes_contain(const test_codes_t* codes, uint32_t code);

/** 0 if the code is not valid. */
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
 * NULL, or a description of the first disagreement valid until the next call.
 * `seed` chooses the sizes of the outputs of the normalization continued over calls.
 */
const char* test_normalization_disagreement(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_normalization_form_t form,
  const uint8_t* p,
  size_t n,
  uint64_t seed
);

/** False if a character has no code. */
bool test_unicode_to_text(const nk_encoding_t* enc, const uint32_t* codes, size_t len, test_buf_t* out);

/**
 * Returns the number of the characters, which may be larger than `cap`. An invalid
 * unit or a code without a character is `INK_CHARSET_UNMAPPED`.
 */
size_t test_text_to_unicode(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  const uint8_t* p,
  size_t n,
  uint32_t* out,
  size_t cap
);

void test_free_normalization_tables(void);

// ============================================================================
//
// The parser
//
// ============================================================================

#define TEST_PARSER_OPTION_BITS 16

/** From the low `TEST_PARSER_OPTION_BITS` bits, with small limits. */
nk_parser_options_t test_parser_options(uint32_t bits);

void test_random_parser_pattern(const nk_encoding_t* enc, test_rng_t* rng, test_buf_t* buf);

/** Returns whether the pattern is parsed. */
bool test_check_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options);

/** False when the tree is too large for the arena. */
bool test_check_light_parser(const nk_encoding_t* enc, const uint8_t* pattern, size_t n, nk_parser_options_t options);

#endif  // NARAKU_TEST_SUPPORT_H
