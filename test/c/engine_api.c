#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/syntax.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/nfa.h>
#include <naraku/internal/engine/state.h>

#include <stdlib.h>
#include <string.h>

// The pattern of `source` in UTF-8, with its single-walk program in
// `*out_program`.
static nk_pattern_t*
new_pattern(const char* source, nk_pattern_options_t options, nk_encoding_cache_t* cache, nk_program_t** out_program) {
  nk_pattern_t* pattern = NULL;
  const uint8_t* bytes = (const uint8_t*)source;
  nk_error_t err =
    nk_pattern_new(bytes, strlen(source), &nk_encoding_utf_8, options, cache, NULL, &pattern, out_program);
  CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source);
  return pattern;
}

static nk_program_t* new_program(const nk_pattern_t* pattern, const nk_encoding_t* enc, nk_encoding_cache_t* cache) {
  nk_program_t* program = NULL;
  CHECK_EQ(nk_program_new(pattern, enc, cache, NULL, &program), NK_SUCCESS, "nk_program_new");
  return program;
}

// The single-walk program in `*program`, or else that of `nk_program_new` in
// `enc` or in the fixed encoding of the pattern.
static nk_error_t first_program(
  const nk_pattern_t* pattern,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* cache,
  nk_program_t** program
) {
  if (*program != NULL) {
    return NK_SUCCESS;
  }
  return nk_program_new(
    pattern,
    nk_pattern_fixed_encoding(pattern) ? nk_pattern_encoding(pattern) : enc,
    cache,
    NULL,
    program
  );
}

static nk_program_t* compile(const char* source, nk_pattern_options_t options, nk_encoding_cache_t* cache) {
  nk_program_t* program = NULL;
  nk_pattern_t* pattern = new_pattern(source, options, cache, &program);
  if (pattern != NULL) {
    first_program(pattern, &nk_encoding_utf_8, cache, &program);
  }
  nk_pattern_free(pattern);
  CHECK(program != NULL, "the program of %s", source);
  return program;
}

static void test_pattern(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_program_t* first = NULL;
  nk_pattern_t* pattern = new_pattern("(*timeout=2)(a)]", nk_pattern_options_default(), cache, &first);
  if (pattern != NULL) {
    CHECK(first != NULL && first->enc == &nk_encoding_utf_8, "the first program in the encoding of the source");
    size_t len = 0;
    const nk_parser_warning_t* warnings = nk_pattern_warnings(pattern, &len);
    CHECK_EQ(len, 1, "the warnings");
    CHECK(
      len == 1 && warnings[0].warning == NK_WARN_LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS && warnings[0].offset == 15,
      "the place of the warning"
    );
    const nk_execution_settings_t* settings = nk_pattern_execution_settings(pattern);
    CHECK_EQ(settings->specified, NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS, "the settings specified");
    CHECK_EQ(settings->match_limits.match_timeout_ns, UINT64_C(2000000000), "the timeout specified");
    const nk_encoding_t* encodings[] = {&nk_encoding_utf_8, &nk_encoding_euc_jp, &nk_encoding_us_ascii};
    for (size_t i = 0; i < sizeof(encodings) / sizeof(encodings[0]); i++) {
      nk_program_t* program = new_program(pattern, encodings[i], cache);
      if (program == NULL) {
        continue;
      }
      CHECK_EQ(nk_program_num_captures(program), 1, "the groups in the encoding %zu", i);
      CHECK(nk_program_size(program) >= sizeof(*program), "the size in the encoding %zu", i);
      nk_program_free(program);
    }
    nk_pattern_free(pattern);
  }
  nk_program_free(first);
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  nk_error_t error;
  size_t offset;
  size_t length;
} error_case_t;

// The errors of parsing and of the checks, which `nk_pattern_new` returns with
// no pattern, before those that the encoding may change.
static void test_pattern_errors(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const error_case_t cases[] = {
    {"ab)", NK_ERR_UNMATCHED_CLOSE_PARENTHESIS, 2, 1},
    {"(?=\\g<1>)(a\\K)", NK_ERR_KEEP_IN_LOOKAROUND, 3, 5},
    {"(?=\\g<b>)(?<a>\\K)(?<b>x\\g<a>)", NK_ERR_KEEP_IN_LOOKAROUND, 3, 5},
    {"(?=\\g<a>)(?<a>(?<k>y\\K))", NK_ERR_KEEP_IN_LOOKAROUND, 3, 5},
    {"(?<a>(?=x\\g<a>)\\K)", NK_ERR_KEEP_IN_LOOKAROUND, 9, 5},
    {"(a|\\g<1>)", NK_ERR_RECURSION_AT_SAME_POSITION, 3, 5},
    {"[\\p{NoSuchName}aa]", NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN, 4, 10},
    {"(**must_be_memoizable)(a|\\g<1>b)", NK_ERR_RECURSION_AT_SAME_POSITION, 25, 5},
    {"(*string_escapes)(*class_sets)[^\\q{ab}](a|\\g<1>)", NK_ERR_RECURSION_AT_SAME_POSITION, 42, 5},
    {"(**no_backtrack)(*character_names)(\\w+)\\1\\N{NO SUCH NAME}", NK_ERR_INVALID_CHAR_NAME_IN_PATTERN, 44, 12},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const error_case_t* c = &cases[i];
    const uint8_t* bytes = (const uint8_t*)c->source;
    nk_pattern_t* pattern = NULL;
    nk_program_t* program = NULL;
    nk_parser_error_t error = {.error = NK_SUCCESS};
    nk_error_t err = nk_pattern_new(
      bytes,
      strlen(c->source),
      &nk_encoding_utf_8,
      nk_pattern_options_default(),
      cache,
      &error,
      &pattern,
      &program
    );
    CHECK_EQ(err, c->error, "the error of %s", c->source);
    CHECK(pattern == NULL && program == NULL, "no pattern of %s", c->source);
    CHECK(
      error.error == err && error.offset == c->offset && error.length == c->length,
      "the place of the error of %s: %zu, %zu",
      c->source,
      error.offset,
      error.length
    );
    nk_pattern_free(pattern);
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

// An error that the encoding of a program may change is not one of
// `nk_pattern_new`, and `nk_program_new` of the encoding returns it.
static void test_program_errors(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.must_be_memoizable = true;
  nk_program_t* program = NULL;
  nk_pattern_t* pattern = new_pattern("(a*)\\1", options, cache, &program);
  if (pattern != NULL) {
    CHECK(program == NULL, "no single-walk program");
    nk_parser_error_t error = {.error = NK_SUCCESS};
    nk_error_t err = nk_program_new(pattern, &nk_encoding_utf_8, cache, &error, &program);
    CHECK_EQ(err, NK_ERR_NOT_MEMOIZABLE, "an error of compiling");
    CHECK(program == NULL, "no program");
    CHECK(error.error == err && error.offset == 0 && error.length == 6, "the place of the error of compiling");
    nk_pattern_free(pattern);
  }

  options = nk_pattern_options_default();
  options.parser_options.ignore_case = true;
  pattern = new_pattern("(*class_sets)[^[:alpha:]][aa]", options, cache, &program);
  if (pattern != NULL) {
    CHECK(program == NULL, "no single-walk program of a complement of strings in UTF-8");
    size_t len = 0;
    const nk_parser_warning_t* warnings = nk_pattern_warnings(pattern, &len);
    CHECK(
      len == 1 && warnings[0].warning == NK_WARN_DUPLICATE_RANGE_IN_CHAR_CLASS && warnings[0].offset == 27,
      "the warning of a pattern with no single-walk program"
    );
    nk_parser_error_t error = {.error = NK_SUCCESS};
    CHECK_EQ(
      nk_program_new(pattern, &nk_encoding_utf_8, cache, &error, &program),
      NK_ERR_COMPLEMENT_OF_STRINGS,
      "the error in UTF-8"
    );
    CHECK(error.offset == 13 && error.length == 12, "the place of the error in UTF-8");
    program = new_program(pattern, &nk_encoding_us_ascii, cache);
    CHECK(program != NULL, "the program in US-ASCII");
    nk_program_free(program);
    nk_pattern_free(pattern);
  }
  const uint8_t source[] = "(*class_sets)[^[:alpha:]]";
  program = NULL;
  pattern = NULL;
  CHECK_EQ(
    nk_pattern_new(source, 25, &nk_encoding_us_ascii, options, cache, NULL, &pattern, &program),
    NK_SUCCESS,
    "the pattern in US-ASCII"
  );
  CHECK(program == NULL, "no single-walk program of a pattern of the case folding");
  if (pattern != NULL) {
    program = new_program(pattern, &nk_encoding_us_ascii, cache);
    CHECK(program != NULL && program->enc == &nk_encoding_us_ascii, "the program in US-ASCII");
  }
  nk_program_free(program);
  nk_pattern_free(pattern);
  nk_encoding_cache_free(cache);
}

// With no `out_single_walk_program`, `nk_pattern_new` returns the errors and
// the warnings of the checks, and `nk_program_new` the errors of compiling.
static void test_pattern_without_single_walk_program(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.must_be_memoizable = true;
  nk_pattern_t* pattern = new_pattern("(a*)\\1[aa]", options, cache, NULL);
  if (pattern != NULL) {
    size_t len = 0;
    const nk_parser_warning_t* warnings = nk_pattern_warnings(pattern, &len);
    CHECK(
      len == 1 && warnings[0].warning == NK_WARN_DUPLICATE_RANGE_IN_CHAR_CLASS && warnings[0].offset == 8,
      "the warning of the checks"
    );
    CHECK_EQ(nk_pattern_num_captures(pattern), 1, "the captures");
    nk_program_t* program = NULL;
    CHECK_EQ(
      nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &program),
      NK_ERR_NOT_MEMOIZABLE,
      "an error of compiling"
    );
    nk_pattern_free(pattern);
  }

  const uint8_t source[] = "(?<=a\\K)";
  pattern = NULL;
  nk_parser_error_t error = {.error = NK_SUCCESS};
  CHECK_EQ(
    nk_pattern_new(source, 8, &nk_encoding_utf_8, nk_pattern_options_default(), cache, &error, &pattern, NULL),
    NK_ERR_KEEP_IN_LOOKAROUND,
    "an error of the checks"
  );
  CHECK(pattern == NULL && error.error == NK_ERR_KEEP_IN_LOOKAROUND, "no pattern on an error of the checks");
  nk_encoding_cache_free(cache);
}

// Whether the programs have the same counts and the same bytes of the arrays
// of their bodies, but the pointers into each block at the same offsets; the
// header of a body has padding that no one writes.
static bool same_program(const nk_program_t* a, const nk_program_t* b) {
  const ink_program_body_t* x = ink_program_body(a);
  const ink_program_body_t* y = ink_program_body(b);
  if (
    a->enc != b->enc || a->num_captures != b->num_captures || a->max_dfa_cache_size != b->max_dfa_cache_size ||
    a->max_pike_cache_size != b->max_pike_cache_size || a->full_compile_ops != b->full_compile_ops ||
    a->tail_size != b->tail_size || memcmp(&a->match_limits, &b->match_limits, sizeof(a->match_limits)) != 0 ||
    memcmp(&a->match_options, &b->match_options, sizeof(a->match_options)) != 0 || x->size != y->size ||
    x->num_insns != y->num_insns || x->num_strs != y->num_strs || x->num_fold_strs != y->num_fold_strs ||
    x->num_folds != y->num_folds || x->num_sets != y->num_sets || x->num_group_lists != y->num_group_lists ||
    x->num_repeats != y->num_repeats || x->num_memo_locations != y->num_memo_locations ||
    x->memo_keys != y->memo_keys || x->prefilter.kind != y->prefilter.kind || x->fast_compile != y->fast_compile ||
    x->absences_data != NULL || y->absences_data != NULL
  ) {
    return false;
  }
  const uint8_t* p = (const uint8_t*)x;
  const uint8_t* q = (const uint8_t*)y;
  for (size_t i = sizeof(ink_program_body_t); i < x->size; i += sizeof(uintptr_t)) {
    size_t n = x->size - i < sizeof(uintptr_t) ? x->size - i : sizeof(uintptr_t);
    if (memcmp(p + i, q + i, n) == 0) {
      continue;
    }
    uintptr_t u = 0;
    uintptr_t v = 0;
    memcpy(&u, p + i, n);
    memcpy(&v, q + i, n);
    bool inside = n == sizeof(uintptr_t) && u >= (uintptr_t)p && u <= (uintptr_t)p + x->size && v >= (uintptr_t)q &&
                  v <= (uintptr_t)q + y->size;
    if (!inside || u - (uintptr_t)p != v - (uintptr_t)q) {
      return false;
    }
  }
  return true;
}

// The single-walk compile makes the program of `nk_pattern_new` only for the
// patterns that it takes, the same as that of `nk_program_new`; for the others
// the program is NULL with no error.
static void test_single_walk_program(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_pattern_options_t memoizable = nk_pattern_options_default();
  memoizable.must_be_memoizable = true;
  const struct {
    const char* source;
    const nk_encoding_t* enc;
    nk_pattern_options_t options;
    bool taken;
  } cases[] = {
    {"abc", &nk_encoding_utf_8, nk_pattern_options_default(), true},
    {"\\A(?:[a-z]+|\\d)*x?\\z", &nk_encoding_utf_8, nk_pattern_options_default(), true},
    {"(a)\\1", &nk_encoding_utf_8, nk_pattern_options_default(), false},
    {"(?<=a)b", &nk_encoding_utf_8, nk_pattern_options_default(), false},
    {"(?i)a", &nk_encoding_utf_8, nk_pattern_options_default(), false},
    {"abc", &nk_encoding_utf_8, memoizable, false},
    {"abc", &nk_encoding_euc_jp, nk_pattern_options_default(), false},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const uint8_t* bytes = (const uint8_t*)cases[i].source;
    nk_pattern_t* pattern = NULL;
    nk_program_t* single_walk = NULL;
    nk_parser_error_t error = {.error = NK_ERR_INTERNAL_ERROR};
    nk_error_t err = nk_pattern_new(
      bytes,
      strlen(cases[i].source),
      cases[i].enc,
      cases[i].options,
      cache,
      &error,
      &pattern,
      &single_walk
    );
    if (!CHECK_EQ(err, NK_SUCCESS, "the pattern of the case %zu", i)) {
      continue;
    }
    CHECK_EQ(error.error, NK_SUCCESS, "no error of the case %zu", i);
    CHECK_EQ(single_walk != NULL, cases[i].taken, "the single-walk program of the case %zu", i);
    nk_program_t* program = new_program(pattern, cases[i].enc, cache);
    if (single_walk != NULL && program != NULL) {
      CHECK(same_program(single_walk, program), "the program of nk_program_new of the case %zu", i);
    }
    nk_program_free(program);
    nk_program_free(single_walk);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
}

// `nk_program_new` makes the same program and the same error from the parse
// result that the pattern keeps as from its source after it is released.
static void test_program_of_parse_result(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_pattern_options_t memoizable = nk_pattern_options_default();
  memoizable.must_be_memoizable = true;
  nk_pattern_options_t ignore_case = nk_pattern_options_default();
  ignore_case.parser_options.ignore_case = true;
  const struct {
    const char* source;
    nk_pattern_options_t options;
  } cases[] = {
    {"abc", nk_pattern_options_default()},
    {"(?<x>a|bc)+\\k<x>d", nk_pattern_options_default()},
    {"(?i)stra\\u00DFe|\\p{Greek}+", nk_pattern_options_default()},
    {"(a(?:b|c)*?)\\1(?=d)\\g<1>?", nk_pattern_options_default()},
    {"(a*)\\1", memoizable},
    {"(*class_sets)[^[:alpha:]][aa]", ignore_case},
  };
  const nk_encoding_t* encodings[] = {&nk_encoding_utf_8, &nk_encoding_euc_jp, &nk_encoding_us_ascii};
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_pattern_t* pattern = new_pattern(cases[i].source, cases[i].options, cache, NULL);
    if (pattern == NULL) {
      continue;
    }
    nk_program_t* kept[sizeof(encodings) / sizeof(encodings[0])] = {NULL};
    nk_parser_error_t kept_errors[sizeof(encodings) / sizeof(encodings[0])];
    nk_error_t kept_errs[sizeof(encodings) / sizeof(encodings[0])];
    for (size_t e = 0; e < sizeof(encodings) / sizeof(encodings[0]); e++) {
      kept_errs[e] = nk_program_new(pattern, encodings[e], cache, &kept_errors[e], &kept[e]);
    }
    nk_pattern_release_parse_result(pattern);
    nk_pattern_release_parse_result(pattern);
    for (size_t e = 0; e < sizeof(encodings) / sizeof(encodings[0]); e++) {
      nk_program_t* parsed = NULL;
      nk_parser_error_t error;
      nk_error_t err = nk_program_new(pattern, encodings[e], cache, &error, &parsed);
      CHECK_EQ(err, kept_errs[e], "the error of %s in the encoding %zu", cases[i].source, e);
      CHECK(
        error.error == kept_errors[e].error && error.offset == kept_errors[e].offset &&
          error.length == kept_errors[e].length,
        "the place of the error of %s in the encoding %zu",
        cases[i].source,
        e
      );
      CHECK_EQ(parsed != NULL, kept[e] != NULL, "the program of %s in the encoding %zu", cases[i].source, e);
      if (parsed != NULL && kept[e] != NULL) {
        CHECK(same_program(parsed, kept[e]), "the same program of %s in the encoding %zu", cases[i].source, e);
      }
      nk_program_free(parsed);
      nk_program_free(kept[e]);
    }
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
}

// The patterns of which `nk_program_new` may return an error of the pattern.
static void test_may_have_program_errors(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  static const struct {
    const char* source;
    bool no_backtrack;
    bool must_be_memoizable;
    bool expected;
  } cases[] = {
    {"(a*)\\1[^a]", false, false, false},
    {"(*class_sets)[a[b]]", false, false, false},
    {"(*class_sets)[^a]", false, false, true},
    {"(*class_sets)[\\P{Alpha}]", false, false, true},
    {"(**no_backtrack)a", false, false, true},
    {"(**must_be_memoizable)a", false, false, true},
    {"a", true, false, true},
    {"a", false, true, true},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_pattern_options_t options = nk_pattern_options_default();
    options.no_backtrack = cases[i].no_backtrack;
    options.must_be_memoizable = cases[i].must_be_memoizable;
    nk_pattern_t* pattern = new_pattern(cases[i].source, options, cache, NULL);
    if (pattern != NULL) {
      CHECK(
        nk_pattern_may_have_program_errors(pattern) == cases[i].expected,
        "may have program errors: %s",
        cases[i].source
      );
      nk_pattern_free(pattern);
    }
  }
  nk_encoding_cache_free(cache);
}

static void test_num_captures(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const struct {
    const char* source;
    size_t num_captures;
  } cases[] = {
    {"a", 0},
    {"(a)(?:b)(c)", 2},
    {"(a(b(c)))", 3},
    {"(?=(a))a(?!(b))", 2},
    {"(?<x>a)(b)", 1},
    {"(?<x>a)(?<x>b)(?<y>c)", 3},
    {"(?i:(a))|(?>(b))", 2},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* first = NULL;
    nk_pattern_t* pattern = new_pattern(cases[i].source, nk_pattern_options_default(), cache, &first);
    if (pattern == NULL) {
      continue;
    }
    size_t n = nk_pattern_num_captures(pattern);
    CHECK_EQ(n, cases[i].num_captures, "the groups of %s", cases[i].source);
    first_program(pattern, &nk_encoding_utf_8, cache, &first);
    if (CHECK(first != NULL, "the first program of %s", cases[i].source)) {
      CHECK_EQ(nk_program_num_captures(first), n, "the groups of the first program of %s", cases[i].source);
    }
    nk_program_t* program = new_program(pattern, &nk_encoding_euc_jp, cache);
    if (program != NULL) {
      CHECK_EQ(nk_program_num_captures(program), n, "the groups of the program in EUC-JP of %s", cases[i].source);
      nk_program_free(program);
    }
    nk_program_free(first);
    nk_pattern_free(pattern);
  }

  nk_program_t* program = NULL;
  nk_pattern_t* pattern = new_pattern("(**no_backtrack)(\\w+)\\1", nk_pattern_options_default(), cache, &program);
  if (pattern != NULL) {
    CHECK(program == NULL, "no first program");
    CHECK_EQ(nk_pattern_num_captures(pattern), 1, "the groups of a pattern with no first program");
    nk_pattern_free(pattern);
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

static void test_host_settings(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  nk_program_t* program = compile("(a|ab)*c", options, cache);
  if (program != NULL) {
    CHECK(nk_program_linear_time(program), "memoized");
    nk_program_free(program);
  }
  program = compile("(a*)\\1", options, cache);
  if (program != NULL) {
    CHECK(!nk_program_linear_time(program), "a back reference is not memoized");
    nk_program_free(program);
  }
  options.no_backtrack = true;
  program = compile("a*b", options, cache);
  if (program != NULL) {
    CHECK(nk_program_linear_time(program), "no backtracking");
    nk_program_free(program);
  }
  program = NULL;
  nk_pattern_t* pattern = new_pattern("(a*)\\1", options, cache, &program);
  if (pattern != NULL) {
    CHECK(program == NULL, "no first program with the host's no_backtrack");
    nk_program_t* failed = NULL;
    CHECK_EQ(
      nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &failed),
      NK_ERR_BACKTRACKING_REQUIRED,
      "the host's no_backtrack"
    );
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
}

static void test_merged_limits(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const struct {
    uint64_t host;
    const char* source;
    uint64_t timeout_ns;
  } timeouts[] = {
    {0, "(*timeout=2)a", UINT64_C(2000000000)},
    {UINT64_C(1000000000), "(*timeout=2)a", UINT64_C(1000000000)},
    {UINT64_C(3000000000), "(*timeout=2)a", UINT64_C(2000000000)},
    {UINT64_C(3000000000), "a", UINT64_C(3000000000)},
  };
  for (size_t i = 0; i < sizeof(timeouts) / sizeof(timeouts[0]); i++) {
    nk_pattern_options_t options = nk_pattern_options_default();
    options.match_limits.match_timeout_ns = timeouts[i].host;
    nk_program_t* program = compile(timeouts[i].source, options, cache);
    if (program != NULL) {
      CHECK_EQ(nk_program_match_limits(program)->match_timeout_ns, timeouts[i].timeout_ns, "the timeout %zu", i);
      nk_program_free(program);
    }
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_limits.max_match_stack_size = 1000;
  options.match_options.memo_table = NK_MEMO_TABLE_STRATEGY_KEEP_ALL;
  nk_program_t* program = compile("(**max_match_stack_size=100)(**memo_table=evict)a", options, cache);
  if (program != NULL) {
    CHECK_EQ(nk_program_match_limits(program)->max_match_stack_size, 100, "the lower limit of the pattern");
    CHECK_EQ(nk_program_match_options(program)->memo_table, NK_MEMO_TABLE_STRATEGY_EVICT, "the strategy specified");
    nk_program_free(program);
  }
  program = compile("(**max_memo_table_size=100)a", options, cache);
  if (program != NULL) {
    const nk_match_limits_t* limits = nk_program_match_limits(program);
    CHECK_EQ(limits->max_memo_table_size, 100, "the memo table lowered by the pattern");
    CHECK_EQ(limits->max_match_stack_size, 1000, "the stack of the host");
    nk_program_free(program);
  }
  options.match_limits.max_match_stack_size = 50;
  program = compile("(**max_match_stack_size=100)a", options, cache);
  if (program != NULL) {
    CHECK_EQ(nk_program_match_limits(program)->max_match_stack_size, 50, "the lower limit of the host");
    CHECK_EQ(
      nk_program_match_options(program)->memo_table,
      NK_MEMO_TABLE_STRATEGY_KEEP_ALL,
      "the strategy of the host"
    );
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

#define MAX_MATCHES 8

typedef struct {
  const char* source;
  const char* str;
  size_t num_matches;
  size_t ranges[MAX_MATCHES][4];
} matches_case_t;

static const matches_case_t MATCHES_CASES[] = {
  {"x*", "abc", 4, {{0, 0}, {1, 1}, {2, 2}, {3, 3}}},
  {"x*", "\xE3\x81\x82\xE3\x81\x84", 3, {{0, 0}, {3, 3}, {6, 6}}},
  {"(a)|",
   "bab",
   4,
   {{0, 0, NK_UNSET, NK_UNSET}, {1, 2, 1, 2}, {2, 2, NK_UNSET, NK_UNSET}, {3, 3, NK_UNSET, NK_UNSET}}},
  {"x", "abc", 0, {{0}}},
  {"a\\K", "aaa", 3, {{1, 1}, {2, 2}, {3, 3}}},
  {"(a)?\\K", "aa", 2, {{1, 1, 0, 1}, {2, 2, 1, 2}}},
  {"a\\K|", "aa", 2, {{1, 1}, {2, 2}}},
  {"\\Ga", "aab", 2, {{0, 1}, {1, 2}}},
  {"\\G", "ab", 1, {{0, 0}}},
};

typedef enum { BY_SEARCH, BY_MATCH_AT, BY_SEARCH_BACKWARD } matching_kind_t;

static const char* const matching_kind_names[] = {"nk_match", "nk_match at a position", "nk_match_backward"};

static nk_span_t starts_of(matching_kind_t kind, size_t len, size_t pos) {
  switch (kind) {
    case BY_SEARCH:
      return (nk_span_t){pos, len};
    case BY_MATCH_AT:
      return (nk_span_t){pos, pos};
    default:
      return (nk_span_t){0, pos};
  }
}

static nk_error_t match_by(
  matching_kind_t kind,
  ink_match_state_t* state,
  nk_encoding_cache_t* cache,
  const uint8_t* str,
  size_t len,
  size_t pos,
  nk_match_t* match,
  bool* matched
) {
  nk_span_t starts = starts_of(kind, len, pos);
  return (kind == BY_SEARCH_BACKWARD ? ink_match_backward_by_state : ink_match_by_state)(
    state,
    cache,
    str,
    len,
    starts,
    false,
    match,
    matched
  );
}

static nk_error_t match_once(
  matching_kind_t kind,
  const nk_program_t* program,
  const nk_match_settings_t* settings,
  nk_encoding_cache_t* cache,
  const uint8_t* str,
  size_t len,
  size_t pos,
  nk_match_t* match,
  bool* matched
) {
  nk_span_t starts = starts_of(kind, len, pos);
  return (kind == BY_SEARCH_BACKWARD ? nk_match_backward : nk_match)(
    program,
    settings,
    cache,
    str,
    len,
    starts,
    false,
    match,
    matched
  );
}

static bool upgraded(const nk_program_t* program) {
  return !ink_program_body(program)->fast_compile;
}

static void test_successive_matches(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  for (size_t i = 0; i < sizeof(MATCHES_CASES) / sizeof(MATCHES_CASES[0]); i++) {
    const matches_case_t* c = &MATCHES_CASES[i];
    nk_program_t* program = compile(c->source, nk_pattern_options_default(), cache);
    if (program == NULL) {
      continue;
    }
    size_t n = nk_program_num_captures(program) + 1;
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    nk_match_iter_t iter;
    nk_match_iter_init(&iter, program, NULL, cache, str, len, (nk_span_t){0, len}, false);
    nk_error_t err = nk_match_iter_next(&iter, &match, &matched);
    size_t found = 0;
    while (err == NK_SUCCESS && matched && found < MAX_MATCHES) {
      if (found < c->num_matches) {
        CHECK(memcmp(captures, c->ranges[found], n * sizeof(nk_span_t)) == 0, "/%s/: the match %zu", c->source, found);
      }
      found++;
      err = nk_match_iter_next(&iter, &match, &matched);
    }
    nk_match_iter_destroy(&iter);
    CHECK_EQ(err, NK_SUCCESS, "/%s/", c->source);
    CHECK_EQ(found, c->num_matches, "/%s/: the matches", c->source);
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

static void test_groups_unset_in_the_next_match(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program =
    cache != NULL ? compile("(a)?(b)?(c)?(d)?(e)?(f)?(g)?(h)?(i)?x", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    const uint8_t str[] = "abcdefghixx";
    nk_span_t captures[10];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    nk_match_iter_t iter;
    nk_match_iter_init(&iter, program, NULL, cache, str, 11, (nk_span_t){0, 11}, false);
    CHECK_EQ(nk_match_iter_next(&iter, &match, &matched), NK_SUCCESS, "the first match");
    CHECK(matched && captures[0].begin == 0 && captures[0].end == 10, "the first match");
    for (size_t g = 1; g <= 9; g++) {
      CHECK(matched && captures[g].begin == g - 1 && captures[g].end == g, "the group %zu of the first match", g);
    }
    CHECK_EQ(nk_match_iter_next(&iter, &match, &matched), NK_SUCCESS, "the second match");
    CHECK(matched && captures[0].begin == 10 && captures[0].end == 11, "the second match");
    for (size_t g = 1; g <= 9; g++) {
      CHECK(matched && captures[g].begin == NK_UNSET, "the group %zu of the second match", g);
    }
    nk_match_iter_destroy(&iter);
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

static void test_match_at(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program = cache != NULL ? compile("\\Gb", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    const uint8_t str[] = "abb";
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    CHECK_EQ(match_once(BY_MATCH_AT, program, NULL, cache, str, 3, 1, &match, &matched), NK_SUCCESS, "at 1");
    CHECK(matched && captures[0].begin == 1 && captures[0].end == 2 && match.tried_at == 1, "the match at 1");
    CHECK_EQ(match_once(BY_MATCH_AT, program, NULL, cache, str, 3, 0, &match, &matched), NK_SUCCESS, "at 0");
    CHECK(!matched, "no match at 0");
    CHECK_EQ(match_once(BY_SEARCH, program, NULL, cache, str, 3, 0, &match, &matched), NK_SUCCESS, "nk_match");
    CHECK(!matched, "`\\G` at the start of the search");
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

static void test_stacks_past_the_state(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  char source[160] = "";
  for (size_t i = 0; i < 40; i++) {
    strcat(source, "(a)");
  }
  strcat(source, "(a|b)*b");
  nk_program_t* program = cache != NULL ? compile(source, nk_pattern_options_default(), cache) : NULL;
  nk_program_t* small = cache != NULL ? compile("(a|b)\\1", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    uint8_t str[80];
    memset(str, 'a', 40);
    for (size_t i = 40; i < 80; i += 2) {
      str[i] = 'a';
      str[i + 1] = 'b';
    }
    nk_span_t captures[42];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, INK_ENGINE_BACKTRACK);
    CHECK_EQ(match_by(BY_MATCH_AT, &state, cache, str, 80, 0, &match, &matched), NK_SUCCESS, "at 0");
    CHECK(matched && captures[0].begin == 0 && captures[0].end == 80, "the match of the whole string");
    CHECK(
      matched && captures[1].begin == 0 && captures[1].end == 1 && captures[41].begin == 78 && captures[41].end == 79,
      "the groups"
    );
    CHECK(state.choices != NULL && state.trail != NULL && state.regs != NULL, "the stacks grown out of the frame kept");
    CHECK_EQ(state.in_frame, 0, "no stack in the frame");
    ink_match_state_destroy(&state);
  }
  if (small != NULL) {
    nk_match_limits_t limits = nk_match_limits_default();
    limits.max_match_stack_size = 1;
    nk_match_settings_t settings = {.match_limits = &limits};
    const uint8_t str[] = "aa";
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    CHECK_EQ(
      match_once(BY_MATCH_AT, small, &settings, cache, str, 2, 0, &match, &matched),
      NK_ERR_MATCH_STACK_LIMIT_EXCEEDED,
      "the stacks in a new state over the limit"
    );
  }
  nk_program_free(program);
  nk_program_free(small);
  nk_encoding_cache_free(cache);
}

// The matching upgrades the program, whose full compile it makes with a cache
// of its own.
static void test_no_encoding_cache(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program =
    cache != NULL ? compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache) : NULL;
  nk_encoding_cache_free(cache);
  if (program != NULL) {
    CHECK(ink_program_body(program)->fast_compile, "a fast compile");
    const uint8_t str[] = "ababababababababababababababababd";
    size_t len = sizeof(str) - 1;
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    CHECK_EQ(match_once(BY_SEARCH, program, NULL, NULL, str, len, 0, &match, &matched), NK_SUCCESS, "nk_match");
    CHECK(matched && captures[0].begin == 0 && captures[0].end == len, "the match of the whole string");
    CHECK(!ink_program_body(program)->fast_compile, "upgraded");
  }
  nk_program_free(program);
}

// `a[bx]c` has no memo place, and each search ticks at each position it fails
// from; the matching after the ticks past `upgrade_ticks` upgrades the program.
static void test_upgrade_by_ticks(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program = cache != NULL ? compile("a[bx]c", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    CHECK(ink_program_body(program)->fast_compile, "a fast compile");
    const uint8_t str[] = "xxxxxxxxxxxxxxxxab";
    size_t len = sizeof(str) - 1;
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = true;
    size_t calls = 0;
    while (ink_program_accumulated_ticks(program) <= NK_DEFAULT_UPGRADE_TICKS && calls <= NK_DEFAULT_UPGRADE_TICKS) {
      CHECK(ink_program_body(program)->fast_compile, "the call %zu by the fast compile", calls);
      CHECK_EQ(match_once(BY_SEARCH, program, NULL, cache, str, len, 0, &match, &matched), NK_SUCCESS, "nk_match");
      CHECK(!matched, "no match");
      calls++;
    }
    CHECK(calls >= 2, "more calls than one by the fast compile");
    CHECK(ink_program_body(program)->fast_compile, "not yet upgraded");
    CHECK_EQ(match_once(BY_SEARCH, program, NULL, cache, str, len, 0, &match, &matched), NK_SUCCESS, "nk_match");
    CHECK(!ink_program_body(program)->fast_compile, "upgraded after %zu calls", calls);
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

static void test_state_after_upgrade(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program =
    cache != NULL ? compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    const ink_program_body_t* fast = ink_program_body(program);
    CHECK(fast->fast_compile, "a fast compile");
    nk_span_t captures[2];
    nk_match_t first_match = {.captures = captures, .tried_at = 0};
    bool matched;
    const uint8_t short_str[] = "abc";
    nk_match_iter_t first;
    nk_match_iter_init(&first, program, NULL, cache, short_str, 3, (nk_span_t){0, 3}, false);
    CHECK_EQ(nk_match_iter_next(&first, &first_match, &matched), NK_SUCCESS, "the first search");
    CHECK(matched && captures[0].begin == 0 && captures[0].end == 3, "the match of the first search");
    const uint8_t long_str[] = "ababababababababababababababababd";
    size_t len = sizeof(long_str) - 1;
    nk_span_t long_captures[2];
    nk_match_t match = {.captures = long_captures, .tried_at = 0};
    CHECK_EQ(match_once(BY_SEARCH, program, NULL, cache, long_str, len, 0, &match, &matched), NK_SUCCESS, "upgrade");
    CHECK(matched && long_captures[0].begin == 0 && long_captures[0].end == len, "the match of the upgrade");
    const ink_program_body_t* full = ink_program_body(program);
    CHECK(full != fast && !full->fast_compile, "the body of the full compile");
    CHECK(program->fast_compile_body == fast, "the body of the fast compile kept");
    ink_match_state_t* st = ink_match_iter_state(&first);
    ink_match_state_set_engine(st, INK_ENGINE_BACKTRACK);
    CHECK_EQ(nk_match_iter_next(&first, &match, &matched), NK_SUCCESS, "the next search by the full compile");
    CHECK(!matched, "no next match");
    CHECK(st->memo.prog == NULL || st->memo.prog == full, "the memo table of the first state");
    CHECK(
      st->extra == NULL || st->extra->absences.prog == NULL || st->extra->absences.prog == full,
      "the absences of the first state"
    );
    ink_match_state_set_engine(st, INK_ENGINE_DFA);
    CHECK_EQ(nk_match_iter_next(&first, &match, &matched), NK_SUCCESS, "by the DFA");
    for (size_t r = 0; program->cache != NULL && r < INK_DFA_ROLES; r++) {
      const ink_program_body_t* by = program->cache->dfas[r].prog;
      CHECK(by == NULL || by == full || by == full->absences_data, "the DFA %zu of the program cache", r);
    }
    nk_match_iter_destroy(&first);
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

// Searches `str` for `a[bx]c` by `program`, and returns whether the search has
// upgraded it.
static bool search_upgrades(
  nk_program_t* program,
  const nk_match_settings_t* settings,
  nk_encoding_cache_t* cache,
  const char* str
) {
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched;
  size_t len = strlen(str);
  CHECK_EQ(
    match_once(BY_SEARCH, program, settings, cache, (const uint8_t*)str, len, 0, &match, &matched),
    NK_SUCCESS,
    "nk_match %s",
    str
  );
  CHECK(matched == (len >= 3 && strcmp(str + len - 3, "abc") == 0), "the match in %s", str);
  return !ink_program_body(program)->fast_compile;
}

// `upgrade_len` of the program, or of a matching, upgrades the program at the
// start of a matching of a longer string.
static void test_upgrade_len(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = 5;
  nk_program_t* program = cache != NULL ? compile("a[bx]c", options, cache) : NULL;
  if (program != NULL) {
    CHECK(!search_upgrades(program, NULL, cache, "xxabc"), "no upgrade at the length 5");
    nk_match_settings_t settings = {0};
    CHECK(search_upgrades(program, &settings, cache, "xxxabc"), "the program's limit with no override");
  }
  nk_program_free(program);
  program = cache != NULL ? compile("a[bx]c", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    nk_match_options_t by_matching = nk_match_options_default();
    by_matching.upgrade_len = 3;
    nk_match_settings_t settings = {.match_options = &by_matching};
    CHECK(!search_upgrades(program, &settings, cache, "abc"), "no upgrade at the length 3 of the matching");
    CHECK(search_upgrades(program, &settings, cache, "xabc"), "an upgrade at the length 4 of the matching");
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

// 0 for `upgrade_len` or `upgrade_ticks` at the head of the pattern or in
// the options of the compilation compiles the full compile from the start,
// and 0 in the options of a matching upgrades the program at its start. A
// setting at the head of the pattern replaces that option alone.
static void test_upgrade_at_start(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  static const char* const sources[] = {"(**upgrade_len=0)a[bx]c", "(**upgrade_ticks=0)a[bx]c"};
  for (size_t i = 0; i < 2; i++) {
    nk_program_t* program = cache != NULL ? compile(sources[i], nk_pattern_options_default(), cache) : NULL;
    if (program != NULL) {
      CHECK(!ink_program_body(program)->fast_compile, "the full compile of %s", sources[i]);
    }
    nk_program_free(program);
  }
  for (size_t i = 0; i < 2; i++) {
    nk_pattern_options_t options = nk_pattern_options_default();
    *(i == 0 ? &options.match_options.upgrade_len : &options.match_options.upgrade_ticks) = 0;
    nk_program_t* program = cache != NULL ? compile("a[bx]c", options, cache) : NULL;
    if (program != NULL) {
      CHECK(!ink_program_body(program)->fast_compile, "the full compile by the option %zu", i);
    }
    nk_program_free(program);
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_ticks = 9;
  nk_program_t* program = cache != NULL ? compile("(**upgrade_len=7)a[bx]c", options, cache) : NULL;
  if (program != NULL) {
    CHECK(ink_program_body(program)->fast_compile, "a fast compile with the setting 7");
    CHECK_EQ(nk_program_match_options(program)->upgrade_len, 7, "upgrade_len of the setting");
    CHECK_EQ(nk_program_match_options(program)->upgrade_ticks, 9, "upgrade_ticks of the options");
  }
  nk_program_free(program);
  for (size_t i = 0; i < 2; i++) {
    program = cache != NULL ? compile("a[bx]c", nk_pattern_options_default(), cache) : NULL;
    if (program != NULL) {
      nk_match_options_t by_matching = nk_match_options_default();
      *(i == 0 ? &by_matching.upgrade_len : &by_matching.upgrade_ticks) = 0;
      nk_match_settings_t settings = {.match_options = &by_matching};
      CHECK(search_upgrades(program, &settings, cache, "abc"), "an upgrade by the option %zu of the first matching", i);
    }
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

// `upgrade_ticks` of the program, or of a matching, upgrades the program after
// the matchings have taken more ticks: the first search of `a[bx]c` takes some.
static void test_upgrade_ticks(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_ticks = 1;
  nk_program_t* program = cache != NULL ? compile("a[bx]c", options, cache) : NULL;
  if (program != NULL) {
    CHECK(!search_upgrades(program, NULL, cache, "xxxxab"), "no upgrade by the first search");
    CHECK(search_upgrades(program, NULL, cache, "xxxxab"), "an upgrade by the second search");
  }
  nk_program_free(program);
  program = cache != NULL ? compile("a[bx]c", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    CHECK(!search_upgrades(program, NULL, cache, "xxxxab"), "no upgrade by the first search");
    CHECK(!search_upgrades(program, NULL, cache, "xxxxab"), "no upgrade by the default upgrade_ticks");
    nk_match_options_t by_matching = nk_match_options_default();
    by_matching.upgrade_ticks = 1;
    nk_match_settings_t settings = {.match_options = &by_matching};
    CHECK(search_upgrades(program, &settings, cache, "xxxxab"), "an upgrade by upgrade_ticks of the matching");
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

static const char* const blowing_up = "ababababababababababababababababd";

// The end of the match of `str` from `pos`, `NK_UNSET` if none.
static size_t
match_end(const nk_program_t* program, nk_encoding_cache_t* cache, matching_kind_t kind, const char* str, size_t pos) {
  nk_span_t captures[2];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_error_t err = match_once(kind, program, NULL, cache, (const uint8_t*)str, strlen(str), pos, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "%s on %s", matching_kind_names[kind], str);
  return err == NK_SUCCESS && matched ? captures[0].end : NK_UNSET;
}

// Each kind of the matchings upgrades the program at its start or on the way.
static void test_matchings_upgrade(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_pattern_options_t at_start = nk_pattern_options_default();
  at_start.match_options.upgrade_len = 3;
  size_t len = strlen(blowing_up);
  for (matching_kind_t kind = BY_SEARCH; kind <= BY_SEARCH_BACKWARD; kind++) {
    const char* name = matching_kind_names[kind];
    bool backward = kind == BY_SEARCH_BACKWARD;
    nk_program_t* program = compile("a[bx]c", at_start, cache);
    if (program != NULL) {
      CHECK(!upgraded(program), "no matching yet");
      CHECK_EQ(match_end(program, cache, kind, "abc", backward ? 3 : 0), 3, "%s on abc", name);
      CHECK(!upgraded(program), "%s by the fast compile", name);
      CHECK_EQ(match_end(program, cache, kind, "xabc", backward ? 4 : 1), 4, "%s on xabc", name);
      CHECK(upgraded(program), "%s upgraded at the start", name);
      CHECK_EQ(match_end(program, cache, kind, "xabc", backward ? 4 : 1), 4, "%s again", name);
    }
    nk_program_free(program);
    program = compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache);
    if (program != NULL) {
      CHECK_EQ(match_end(program, cache, kind, "abc", backward ? 3 : 0), 3, "%s on abc", name);
      CHECK(!upgraded(program), "%s by the fast compile", name);
      CHECK_EQ(match_end(program, cache, kind, blowing_up, backward ? len : 0), len, "%s blowing up", name);
      CHECK(upgraded(program), "%s upgraded on the way", name);
      CHECK_EQ(match_end(program, cache, kind, blowing_up, backward ? len : 0), len, "%s after the upgrade", name);
    }
    nk_program_free(program);
  }
  nk_program_t* program = compile("a[bx]c", at_start, cache);
  if (program != NULL) {
    const uint8_t str[] = "xabcabc";
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    nk_match_iter_t iter;
    nk_match_iter_init(&iter, program, NULL, cache, str, 7, (nk_span_t){0, 7}, false);
    CHECK_EQ(nk_match_iter_next(&iter, &match, &matched), NK_SUCCESS, "the first match");
    CHECK(matched && captures[0].end == 4 && upgraded(program), "upgraded by the first match");
    CHECK_EQ(nk_match_iter_next(&iter, &match, &matched), NK_SUCCESS, "next");
    CHECK(matched && captures[0].end == 7, "the next match");
    nk_match_iter_destroy(&iter);
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

static bool check_whole_match(
  nk_program_t* program,
  nk_encoding_cache_t* cache,
  const char* str,
  size_t group_start,
  size_t group_end,
  const char* what
) {
  nk_span_t captures[2];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  size_t len = strlen(str);
  bool before = upgraded(program);
  CHECK_EQ(
    match_once(BY_SEARCH, program, NULL, cache, (const uint8_t*)str, len, 0, &match, &matched),
    NK_SUCCESS,
    "%s",
    what
  );
  CHECK(
    matched && captures[0].begin == 0 && captures[0].end == len && captures[1].begin == group_start &&
      captures[1].end == group_end,
    "the match of %s",
    what
  );
  return !before && upgraded(program);
}

// Releasing the body of the fast compile does nothing before the upgrade or
// after it was released, and leaves the matchings as they were.
static void test_release_fast_compile(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program =
    cache != NULL ? compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    nk_program_release_fast_compile(program);
    CHECK(ink_program_body(program)->fast_compile, "the fast compile after the release before the upgrade");
    check_whole_match(program, cache, "abc", 1, 2, "abc before the upgrade");
    CHECK(check_whole_match(program, cache, blowing_up, NK_UNSET, NK_UNSET, "the upgrade"), "upgraded");
    CHECK(program->fast_compile_body != NULL, "the body of the fast compile kept");
    size_t size = nk_program_size(program);
    nk_program_release_fast_compile(program);
    CHECK(program->fast_compile_body == NULL, "the body of the fast compile released");
    CHECK(nk_program_size(program) < size, "the size without the body of the fast compile");
    check_whole_match(program, cache, "abc", 1, 2, "abc after the release");
    check_whole_match(program, cache, blowing_up, NK_UNSET, NK_UNSET, "the long string after the release");
    nk_program_release_fast_compile(program);
    CHECK(!ink_program_body(program)->fast_compile, "the full compile after the second release");
    check_whole_match(program, cache, "abc", 1, 2, "abc after the second release");
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  size_t start;
  bool matches;
} exists_case_t;

static void test_match_exists(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const exists_case_t cases[] = {
    {"a", "", 0, false},
    {"a", "xxa", 0, true},
    {"a", "xxa", 3, false},
    {"a", "a", 2, false},
    {"abc", "ab", 0, false},
    {"abc", "xabcx", 1, true},
    {"abc", "xabcx", 2, false},
    {"(a)(b)?", "xxa", 0, true},
    {"(a)(b)?", "xxb", 0, false},
    {"(\\w+)=(\\w+)", "k=v", 0, true},
    {"(\\w+)=(\\w+)", "k=", 0, false},
    {"\\A[a-z]+\\z", "abc", 0, true},
    {"\\A[a-z]+\\z", "ab0", 0, false},
    {"\\A[a-z]+\\z", "abc", 1, false},
    {"a|b", "xxb", 0, true},
    {"a", "xxA", 0, false},
    {"(?i)a", "xxA", 0, true},
    {"\\bab", "xab ab", 0, true},
    {"\\bab", "xab ab", 1, true},
    {"\\bab", "xab", 0, false},
    {"(?<=x)ab", "xab", 1, true},
    {"(?<=y)ab", "xab", 1, false},
    {"ab$", "ab\nx", 0, true},
    {"ab\\z", "ab\nx", 0, false},
    {"\\Ga", "aab", 1, true},
    {"\\Ga", "aab", 2, false},
    {"a\\Kb", "ab", 0, true},
    {"x*", "abc", 3, true},
    {"(a*)\\1b", "aab", 0, true},
    {"(a*)\\1c", "aab", 0, false},
    {"\xE3\x81\x82", "\xE3\x81\x84\xE3\x81\x82", 0, true},
    {"\xE3\x81\x82", "\xE3\x81\x84\xE3\x81\x82", 3, true},
    {"\\X", "", 0, false},
    {"\\X", "a\xCC\x81z", 0, true},
    {"\\X", "a\xCC\x81z", 3, true},
    {"\\X", "ab", 2, false},
  };
  const ink_engine_t engines[] = {INK_ENGINE_AUTO, INK_ENGINE_BACKTRACK, INK_ENGINE_PIKE, INK_ENGINE_DFA};
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const exists_case_t* c = &cases[i];
    nk_program_t* program = compile(c->source, nk_pattern_options_default(), cache);
    if (program == NULL) {
      continue;
    }
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    nk_span_t captures[3];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
      bool matched = !c->matches;
      ink_match_state_t state;
      ink_match_state_init(&state, program, NULL);
      ink_match_state_set_engine(&state, engines[e]);
      CHECK_EQ(match_by(BY_SEARCH, &state, cache, str, len, c->start, &match, &matched), NK_SUCCESS, "/%s/", c->source);
      ink_match_state_destroy(&state);
      CHECK_EQ(matched, c->matches, "nk_match of /%s/ in %zu bytes from %zu (engine %zu)", c->source, len, c->start, e);
      matched = !c->matches;
      ink_match_state_init(&state, program, NULL);
      ink_match_state_set_engine(&state, engines[e]);
      nk_span_t starts = {c->start, len};
      CHECK_EQ(
        ink_match_by_state(&state, cache, str, len, starts, false, NULL, &matched),
        NK_SUCCESS,
        "/%s/",
        c->source
      );
      ink_match_state_destroy(&state);
      CHECK_EQ(
        matched,
        c->matches,
        "nk_match without a match of /%s/ in %zu bytes from %zu (engine %zu)",
        c->source,
        len,
        c->start,
        e
      );
    }
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  size_t source_len;
  const nk_encoding_t* enc;
  bool fixed_encoding;
  bool no_encoding;
  nk_error_t error;
  const nk_encoding_t* pattern_enc;
  bool fixed;
} encoding_case_t;

static void test_pattern_encodings(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const encoding_case_t cases[] = {
    {"a", 1, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"\xC3\xA9", 2, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"[\\u00E9]", 8, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"[a-\\xC3\\xA9]", 12, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"\\p{Alpha}", 9, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"\\p{Lu}", 6, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"a(?#\xC3\xA9)", 7, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"(?x)a#\xC3\xA9", 8, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"(?<\xE5\x90\x8D>a)", 9, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"(?<\xB1\xB2>.)", 8, &nk_encoding_euc_jp, false, false, NK_SUCCESS, &nk_encoding_euc_jp, true},
    {"[[:alpha:]]", 11, &nk_encoding_utf_8, true, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"(*character_names)\\N{LATIN SMALL LETTER A}",
     42,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_utf_8,
     true},
    {"(*unicode_consistent)(*character_names)\\N{LATIN SMALL LETTER A}",
     63,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_us_ascii,
     false},
    {"a\0", 2, &nk_encoding_utf_16le, false, false, NK_SUCCESS, &nk_encoding_utf_16le, true},
    {"\\u3042", 6, &nk_encoding_euc_jp, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"\\u0041", 6, &nk_encoding_windows_31j, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"\\u3042", 6, &nk_encoding_windows_31j, true, false, NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING, NULL, false},
    {"\\u3042", 6, &nk_encoding_ascii_8bit, false, true, NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING, NULL, false},
    {"\xA4\xA2\\u3042",
     8,
     &nk_encoding_euc_jp,
     false,
     false,
     NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING,
     NULL,
     false},
    {"\\u3042\\xA4\\xA2",
     14,
     &nk_encoding_euc_jp,
     false,
     false,
     NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING,
     NULL,
     false},
    {"\\x80", 4, &nk_encoding_us_ascii, false, false, NK_SUCCESS, &nk_encoding_ascii_8bit, true},
    {"\\x80", 4, &nk_encoding_us_ascii, true, false, NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE, NULL, false},
    {"(?#\\x80)a", 9, &nk_encoding_us_ascii, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"a", 1, &nk_encoding_utf_8, true, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"\\xC3\\xA9", 8, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"[\\x{E9}]", 8, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"[[:alpha:]]\\w\\X", 15, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"(?<a>.)\\k<a>", 12, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"\\p{Alpha}\\P{ x_Digit }\\p{^Punct}",
     32,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_us_ascii,
     false},
    {"[\\p{XPosixPunct}]", 17, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"[a\\P{Greek}]", 12, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
    {"[[:alpha:]&&\\p{Upper}]", 22, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"(*unicode_consistent)[\\p{Greek}]",
     32,
     &nk_encoding_euc_jp,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_us_ascii,
     false},
    {"(*unicode_consistent)\\p{Lu}", 27, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_us_ascii, false},
    {"(*unicode_consistent)(*character_names)[\\N{LATIN SMALL LETTER A}]",
     65,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_us_ascii,
     false},
    {"(*unicode_consistent)(*character_names)\\N{LATIN SMALL LETTER E WITH ACUTE}",
     74,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_utf_8,
     true},
    {"\\u3042(", 7, &nk_encoding_euc_jp, false, false, NK_ERR_UNTERMINATED_GROUP, NULL, false},
    {"\\x80", 4, &nk_encoding_utf_8, false, false, NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE, NULL, false},
    {"(*unicode_consistent)(*character_names)\\N{LINE FEED}\\N{lf}\\N{NULL}",
     66,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_us_ascii,
     false},
    {"(*unicode_consistent)(*character_names)[\\N{SPACE}\\N{Hyphen-Minus}\\N{DELETE}]",
     76,
     &nk_encoding_euc_jp,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_us_ascii,
     false},
    {"(*unicode_consistent)(*character_names)\\N{NO-BREAK SPACE}",
     57,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_utf_8,
     true},
    {"(*unicode_consistent)(*character_names)\\N{HANGUL JUNGSEONG O-E}",
     63,
     &nk_encoding_utf_8,
     false,
     false,
     NK_SUCCESS,
     &nk_encoding_utf_8,
     true},
    {"(*character_names)\\N{LINE FEED}", 31, &nk_encoding_utf_8, false, false, NK_SUCCESS, &nk_encoding_utf_8, true},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const encoding_case_t* c = &cases[i];
    nk_pattern_options_t options = nk_pattern_options_default();
    options.fixed_encoding = c->fixed_encoding;
    options.no_encoding = c->no_encoding;
    const uint8_t* bytes = (const uint8_t*)c->source;
    nk_pattern_t* pattern = NULL;
    nk_program_t* program = NULL;
    nk_error_t err = nk_pattern_new(bytes, c->source_len, c->enc, options, cache, NULL, &pattern, &program);
    CHECK_EQ(err, c->error, "the error of the case %zu", i);
    nk_parse_light_result_t lights[] = {
      nk_parse_light(bytes, c->source_len, c->enc, options.parser_options, c->fixed_encoding, c->no_encoding, NULL),
      test_prism_parse_regexp(c->enc, bytes, c->source_len, options.parser_options, c->fixed_encoding, c->no_encoding),
    };
    for (size_t l = 0; l < sizeof(lights) / sizeof(lights[0]); l++) {
      const char* by = l == 0 ? "the light parser" : "prism";
      CHECK_EQ(lights[l].error, c->error, "the error of %s of the case %zu", by, i);
      if (c->error == NK_SUCCESS) {
        CHECK(
          test_light_encoding(lights[l].encoding, c->enc) == c->pattern_enc,
          "the encoding of %s of the case %zu",
          by,
          i
        );
        CHECK_EQ(
          lights[l].encoding != NK_PARSE_LIGHT_ENCODING_NOT_FIXED,
          c->fixed,
          "whether %s fixes the case %zu",
          by,
          i
        );
      }
    }
    if (pattern == NULL) {
      CHECK(program == NULL, "no program of the case %zu", i);
      continue;
    }
    CHECK(nk_pattern_encoding(pattern) == c->pattern_enc, "the encoding of the case %zu", i);
    CHECK_EQ(nk_pattern_fixed_encoding(pattern), c->fixed, "whether the case %zu is fixed", i);
    const nk_encoding_t* written = c->fixed ? c->pattern_enc : c->enc;
    first_program(pattern, c->enc, cache, &program);
    CHECK(program != NULL && program->enc == written, "the program of the case %zu", i);
    nk_program_free(program);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
}

static void test_matching_encodings(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const struct {
    const char* source;
    size_t source_len;
    const nk_encoding_t* enc;
    const nk_encoding_t* str_enc;
    bool ascii_only;
    const nk_encoding_t* expected;
  } cases[] = {
    {"a", 1, &nk_encoding_utf_8, &nk_encoding_utf_8, true, &nk_encoding_utf_8},
    {"a", 1, &nk_encoding_utf_8, &nk_encoding_euc_jp, false, &nk_encoding_euc_jp},
    {"a", 1, &nk_encoding_utf_8, &nk_encoding_us_ascii, true, &nk_encoding_us_ascii},
    {"a", 1, &nk_encoding_utf_8, &nk_encoding_utf_16le, true, NULL},
    {"\xC3\xA9", 2, &nk_encoding_utf_8, &nk_encoding_utf_8, false, &nk_encoding_utf_8},
    {"\xC3\xA9", 2, &nk_encoding_utf_8, &nk_encoding_euc_jp, true, &nk_encoding_utf_8},
    {"\xC3\xA9", 2, &nk_encoding_utf_8, &nk_encoding_euc_jp, false, NULL},
    {"\xC3\xA9", 2, &nk_encoding_utf_8, &nk_encoding_utf_16le, true, NULL},
    {"a\0", 2, &nk_encoding_utf_16le, &nk_encoding_utf_16le, false, &nk_encoding_utf_16le},
    {"a\0", 2, &nk_encoding_utf_16le, &nk_encoding_utf_8, true, NULL},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const uint8_t* bytes = (const uint8_t*)cases[i].source;
    nk_pattern_t* pattern = NULL;
    nk_program_t* program = NULL;
    nk_error_t err = nk_pattern_new(
      bytes,
      cases[i].source_len,
      cases[i].enc,
      nk_pattern_options_default(),
      cache,
      NULL,
      &pattern,
      &program
    );
    nk_program_free(program);
    if (!CHECK_EQ(err, NK_SUCCESS, "the pattern of the case %zu", i)) {
      continue;
    }
    const nk_encoding_t* enc = &nk_encoding_ascii_8bit;
    err = nk_pattern_matching_encoding(pattern, cases[i].str_enc, cases[i].ascii_only, &enc);
    CHECK_EQ(
      err,
      cases[i].expected == NULL ? NK_ERR_INCOMPATIBLE_ENCODING : NK_SUCCESS,
      "the error of the case %zu",
      i
    );
    CHECK(enc == cases[i].expected, "the encoding of the case %zu", i);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
}

static void test_group_names(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const char* source = "(?<b>x)?(?<a>.)(?<b>y)?";
  if (cache != NULL) {
    const uint8_t* bytes = (const uint8_t*)source;
    nk_pattern_new(
      bytes,
      strlen(source),
      &nk_encoding_utf_8,
      nk_pattern_options_default(),
      cache,
      NULL,
      &pattern,
      &program
    );
  }
  if (pattern != NULL) {
    first_program(pattern, &nk_encoding_utf_8, cache, &program);
  }
  if (pattern != NULL && program != NULL) {
    size_t len = 0;
    const nk_group_name_t* names = nk_pattern_group_names(pattern, &len);
    CHECK_EQ(len, 2, "the names");
    CHECK(len == 2 && names[0].name_len == 1 && names[0].name[0] == 'b', "the first name");
    CHECK(len == 2 && names[0].num_groups == 2 && names[0].group_nums[0] == 1 && names[0].group_nums[1] == 3, "b");
    CHECK(len == 2 && names[1].name[0] == 'a' && names[1].num_groups == 1 && names[1].group_nums[0] == 2, "a");
    const uint8_t a[] = "a";
    const uint8_t b[] = "b";
    const uint8_t c[] = "c";
    CHECK_EQ(nk_pattern_group_number(pattern, b, 1, NULL), 3, "the last group of b");
    CHECK_EQ(nk_pattern_group_number(pattern, a, 1, NULL), 2, "the group of a");
    CHECK_EQ(nk_pattern_group_number(pattern, c, 1, NULL), 0, "no group of c");
    CHECK_EQ(nk_pattern_group_number(pattern, b, 0, NULL), 0, "no group of the empty name");
    const struct {
      const char* str;
      uint32_t num;
    } matches[] = {{"xa", 1}, {"ay", 3}, {"xay", 3}, {"a", 3}};
    for (size_t i = 0; i < sizeof(matches) / sizeof(matches[0]); i++) {
      nk_span_t captures[4];
      nk_match_t match = {.captures = captures, .tried_at = 0};
      bool matched = false;
      const uint8_t* str = (const uint8_t*)matches[i].str;
      CHECK_EQ(
        match_once(BY_SEARCH, program, NULL, cache, str, strlen(matches[i].str), 0, &match, &matched),
        NK_SUCCESS,
        "nk_match"
      );
      if (CHECK(matched, "a match of %s", matches[i].str)) {
        CHECK_EQ(nk_pattern_group_number(pattern, b, 1, &match), matches[i].num, "b in %s", matches[i].str);
      }
    }
  }
  nk_program_free(program);
  nk_pattern_free(pattern);
  program = NULL;
  pattern = cache != NULL ? new_pattern("(a)(b)", nk_pattern_options_default(), cache, &program) : NULL;
  nk_program_free(program);
  if (pattern != NULL) {
    size_t len = 1;
    nk_pattern_group_names(pattern, &len);
    CHECK_EQ(len, 0, "no names without a named group");
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const nk_encoding_t* enc;
  const char* str;
  size_t len;
  size_t start;
  size_t begin;
  size_t end;
} backward_case_t;

#define NO_MATCH SIZE_MAX

static void check_backward(const backward_case_t* c, const char* str, size_t len, nk_encoding_cache_t* cache) {
  const uint8_t* bytes = (const uint8_t*)c->source;
  nk_pattern_options_t options = nk_pattern_options_default();
  options.fixed_encoding = true;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  nk_error_t err = nk_pattern_new(bytes, strlen(c->source), c->enc, options, cache, NULL, &pattern, &program);
  if (err == NK_SUCCESS) {
    err = first_program(pattern, c->enc, cache, &program);
  }
  nk_pattern_free(pattern);
  if (!CHECK_EQ(err, NK_SUCCESS, "the pattern /%s/", c->source)) {
    return;
  }
  nk_span_t captures[2];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = true;
  err = match_once(BY_SEARCH_BACKWARD, program, NULL, cache, (const uint8_t*)str, len, c->start, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "/%s/ from %zu", c->source, c->start);
  if (c->begin == NO_MATCH) {
    CHECK(!matched, "/%s/ from %zu: no match", c->source, c->start);
  } else {
    CHECK(
      matched && captures[0].begin == c->begin && captures[0].end == c->end,
      "/%s/ from %zu: (%zu, %zu)",
      c->source,
      c->start,
      c->begin,
      c->end
    );
  }
  nk_program_free(program);
}

static void test_match_backward(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const backward_case_t cases[] = {
    {"a", &nk_encoding_utf_8, "abca", 4, 4, 3, 4},
    {"a", &nk_encoding_utf_8, "abca", 4, 3, 3, 4},
    {"a", &nk_encoding_utf_8, "abca", 4, 2, 0, 1},
    {"a", &nk_encoding_utf_8, "abca", 4, 9, 3, 4},
    {"b|ab", &nk_encoding_utf_8, "ab", 2, 2, 1, 2},
    {"a\\Kb", &nk_encoding_utf_8, "ab", 2, 2, 1, 2},
    {"\\Ga", &nk_encoding_utf_8, "aab", 3, 1, 1, 2},
    {"\\Ga", &nk_encoding_utf_8, "aab", 3, 2, NO_MATCH, NO_MATCH},
    {"a\\G", &nk_encoding_utf_8, "aab", 3, 2, 1, 2},
    {"\\Aa", &nk_encoding_utf_8, "ab", 2, 2, 0, 1},
    {"\\Ab", &nk_encoding_utf_8, "ab", 2, 2, NO_MATCH, NO_MATCH},
    {"x*", &nk_encoding_utf_8, "abc", 3, 3, 3, 3},
    {"^b", &nk_encoding_utf_8, "a\nb\nb", 5, 5, 4, 5},
    {"^b", &nk_encoding_utf_8, "a\nb\nb", 5, 3, 2, 3},
    {"b$", &nk_encoding_utf_8, "bb\nb", 4, 2, 1, 2},
    {"b\\z", &nk_encoding_utf_8, "bb\nb", 4, 2, NO_MATCH, NO_MATCH},
    {"abc", &nk_encoding_utf_8, "abcab", 5, 5, 0, 3},
    {"\xE3\x81\x82", &nk_encoding_utf_8, "\xE3\x81\x82\xE3\x81\x84\xE3\x81\x82", 9, 9, 6, 9},
    {"\xE3\x81\x82", &nk_encoding_utf_8, "\xE3\x81\x82\xE3\x81\x84\xE3\x81\x82", 9, 7, 6, 9},
    {"\xE3\x81\x82", &nk_encoding_utf_8, "\xE3\x81\x82\xE3\x81\x84\xE3\x81\x82", 9, 5, 0, 3},
    {"\\\\", &nk_encoding_shift_jis, "\x83\x5Cx", 3, 3, NO_MATCH, NO_MATCH},
    {"x", &nk_encoding_shift_jis, "\x83\x5Cx", 3, 3, 2, 3},
    // `x*` matches at the last boundary of the characters at or before the start.
    {"x*", &nk_encoding_utf_8, "\xE3\x81\x82\xE3\x81\x84", 6, 4, 3, 3},
    {"x*", &nk_encoding_utf_8, "\xE3\x81\x82\xE3\x81\x84", 6, 2, 0, 0},
    {"x*", &nk_encoding_utf_8, "x\xF0\x9F\x98\x80y", 6, 4, 1, 1},
    {"x*", &nk_encoding_utf_8, "x\xC3\xA9y", 4, 2, 1, 1},
    {"(.)\\1", &nk_encoding_utf_8, "\xE3\x81\x82\xE3\x81\x82\xE3\x81\x84\xE3\x81\x84\xE3\x81\x86", 15, 15, 6, 12},
    {"(.)\\1", &nk_encoding_utf_8, "\xE3\x81\x82\xE3\x81\x82\xE3\x81\x84\xE3\x81\x84\xE3\x81\x86", 15, 5, 0, 6},
    {"(.)\\1", &nk_encoding_utf_8, "x\xF0\x9F\x98\x80\xF0\x9F\x98\x80y", 10, 8, 1, 9},
    {"\\d", &nk_encoding_utf_8, "1\xE3\x81\x82\xF0\x9F\x98\x80\xC3\xA9x", 11, 11, 0, 1},
    {"x*", &nk_encoding_utf_8, "\xE3\x81\x61", 3, 1, 1, 1},
    {"x*", &nk_encoding_utf_8, "\xE3\x81\x82\x81", 4, 3, 3, 3},
    {"x*", &nk_encoding_utf_8, "\xE3\x81\x82\x80\x80\x80\x80\x80\xE3\x81\x82", 11, 7, 7, 7},
    {"x*", &nk_encoding_utf_8, "\xE3\x81\x82\x80\x80\x80\x80\x80\xE3\x81\x82", 11, 10, 8, 8},
    {"x*", &nk_encoding_utf_8, "\x80\x80\x80\x80\x80\x80\x80\x80", 8, 7, 7, 7},
    {"\\d", &nk_encoding_utf_8, "1\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80x", 12, 12, 0, 1},
    {"\\d", &nk_encoding_utf_8, "1\xF0\x9F\x98\x80\x80\x80\x80\xE3\x81x", 11, 11, 0, 1},
    {"x*", &nk_encoding_iso_8859_1, "\xE9\xE9\xE0", 3, 2, 2, 2},
    {"(.)\\1", &nk_encoding_iso_8859_1, "\xE9\xE9\xE0", 3, 3, 0, 2},
    {"\\d", &nk_encoding_iso_8859_1, "1\xE9\xE9\xE9", 4, 4, 0, 1},
    {"x*", &nk_encoding_shift_jis, "\x83\x5C\x83\x5C", 4, 3, 2, 2},
    {"x*", &nk_encoding_shift_jis, "\x83\x5C\x83\x5C", 4, 1, 0, 0},
    {"(.)\\1", &nk_encoding_shift_jis, "\x61\x83\x5C\x83\x5C\x62", 6, 6, 1, 5},
    {"\\d", &nk_encoding_shift_jis, "1\x83\x5C\x83\x5Cx", 6, 6, 0, 1},
    {"x*", &nk_encoding_euc_jp, "a\xA4\xA2\xA4\xA2", 5, 4, 3, 3},
    {"x*", &nk_encoding_euc_jp, "a\xA4\xA2\xA4\xA2", 5, 2, 1, 1},
    {"x*", &nk_encoding_euc_jp, "\x8F\xA1\xA1\x61", 4, 2, 0, 0},
    {"(.)\\1", &nk_encoding_euc_jp, "\xA4\xA2\xA4\xA2", 4, 4, 0, 4},
    {"\\d", &nk_encoding_euc_jp, "1\xA4\xA2\x8F\xA1\xA1\xA4\xA2x", 9, 9, 0, 1},
    {"\\\\", &nk_encoding_shift_jis, "\\\x83\x5C", 3, 3, 0, 1},
    {"\\\\", &nk_encoding_shift_jis, "\x83\x5Cx\\", 4, 4, 3, 4},
    {"\\\\", &nk_encoding_shift_jis, "\x83\x5Cx\\", 4, 2, NO_MATCH, NO_MATCH},
    {"\x82", &nk_encoding_iso_8859_1, "\x82\x82x", 3, 3, 1, 2},
    {"ab", &nk_encoding_utf_8, "abxab", 5, 2, 0, 2},
    {"\xC3\xA9", &nk_encoding_utf_8, "\xC3\xA9\xC3\xA9", 4, 1, 0, 2},
    {"\xA4\xA2", &nk_encoding_euc_jp, "\xA4\xA2\xA4\xA2\xA4", 5, 5, 2, 4},
    {"\xA2\xA4", &nk_encoding_euc_jp, "\xA4\xA2\xA4\xA2", 4, 4, NO_MATCH, NO_MATCH},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_backward(&cases[i], cases[i].str, cases[i].len, cache);
  }

  // Over pieces of the boundaries: `ソ` is 0x83 0x5C in Shift_JIS.
  size_t len = 3 * 4096;
  char* sjis = malloc(len);
  if (CHECK(sjis != NULL, "the string")) {
    for (size_t i = 0; i < len; i += 2) {
      sjis[i] = '\x83';
      sjis[i + 1] = '\x5C';
    }
    const backward_case_t long_cases[] = {
      {"\\\\", &nk_encoding_shift_jis, NULL, len, len, NO_MATCH, NO_MATCH},
      {"\x83\x5C", &nk_encoding_shift_jis, NULL, len, len, len - 2, len},
      {"\x83\x5C", &nk_encoding_shift_jis, NULL, len, 4097, 4096, 4098},
      {"(?<!\x83\x5C)\x83\x5C", &nk_encoding_shift_jis, NULL, len, len - 1, 0, 2},
    };
    for (size_t i = 0; i < sizeof(long_cases) / sizeof(long_cases[0]); i++) {
      check_backward(&long_cases[i], sjis, len, cache);
    }
    free(sjis);
  }

  // More marks than the search keeps in its frame.
  len = 20 * 4096;
  sjis = malloc(len);
  if (CHECK(sjis != NULL, "the longer string")) {
    for (size_t i = 0; i < len; i += 2) {
      sjis[i] = '\x83';
      sjis[i + 1] = '\x5C';
    }
    const backward_case_t longer_cases[] = {
      {"\\\\", &nk_encoding_shift_jis, NULL, len, len, NO_MATCH, NO_MATCH},
      {"\x83\x5C", &nk_encoding_shift_jis, NULL, len, len - 3, len - 4, len - 2},
      {"(?<!\x83\x5C)\x83\x5C", &nk_encoding_shift_jis, NULL, len, len, 0, 2},
      {"x*", &nk_encoding_shift_jis, NULL, len, len - 1, len - 2, len - 2},
    };
    for (size_t i = 0; i < sizeof(longer_cases) / sizeof(longer_cases[0]); i++) {
      check_backward(&longer_cases[i], sjis, len, cache);
    }
    free(sjis);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const nk_encoding_t* enc;
  const char* str;
  size_t len;
  nk_span_t starts;
  size_t begin;
  size_t end;
} table_case_t;

static void check_backward_by_table(const table_case_t* c, bool fast, nk_encoding_cache_t* cache) {
  nk_pattern_options_t options = nk_pattern_options_default();
  options.fixed_encoding = true;
  options.match_options.upgrade_len = fast ? SIZE_MAX : 0;
  options.match_options.upgrade_ticks = fast ? SIZE_MAX : 0;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const uint8_t* source = (const uint8_t*)c->source;
  nk_error_t err = nk_pattern_new(source, strlen(c->source), c->enc, options, cache, NULL, &pattern, &program);
  if (err == NK_SUCCESS) {
    err = first_program(pattern, c->enc, cache, &program);
  }
  nk_pattern_free(pattern);
  if (!CHECK_EQ(err, NK_SUCCESS, "the pattern /%s/", c->source)) {
    return;
  }
  const ink_program_body_t* body = ink_program_body(program);
  ink_prefilter_kind_t kind = body->prefilter.kind;
  CHECK(
    body->fast_compile == fast && kind != INK_PREFILTER_LITERAL && kind != INK_PREFILTER_SETS &&
      kind != INK_PREFILTER_LITERALS,
    "/%s/ (fast compile %d) without a needle",
    c->source,
    fast
  );
  const ink_engine_t engines[] = {INK_ENGINE_AUTO, INK_ENGINE_BACKTRACK};
  for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
    for (int whole = 0; whole < 2; whole++) {
      nk_span_t captures[2];
      nk_match_t match = {.captures = captures, .tried_at = 0};
      bool matched = c->begin == NO_MATCH;
      ink_match_state_t state;
      ink_match_state_init(&state, program, NULL);
      ink_match_state_set_engine(&state, engines[e]);
      err = ink_match_backward_by_state(
        &state,
        cache,
        (const uint8_t*)c->str,
        c->len,
        c->starts,
        whole != 0,
        &match,
        &matched
      );
      ink_match_state_destroy(&state);
      CHECK_EQ(err, NK_SUCCESS, "/%s/ from %zu to %zu", c->source, c->starts.begin, c->starts.end);
      if (c->begin == NO_MATCH) {
        CHECK(
          !matched,
          "/%s/ from %zu to %zu (fast compile %d, engine %zu, whole match %d): no match",
          c->source,
          c->starts.begin,
          c->starts.end,
          fast,
          e,
          whole
        );
      } else {
        CHECK(
          matched && captures[0].begin == c->begin && captures[0].end == c->end,
          "/%s/ from %zu to %zu (fast compile %d, engine %zu, whole match %d): (%zu, %zu)",
          c->source,
          c->starts.begin,
          c->starts.end,
          fast,
          e,
          whole,
          c->begin,
          c->end
        );
      }
    }
  }
  nk_program_free(program);
}

static void test_match_backward_by_table(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  // `1あ2é😀x` in UTF-8.
  static const char utf_8[] =
    "1\xE3\x81\x82"
    "2\xC3\xA9\xF0\x9F\x98\x80x";
  // `ソソx\` in Shift_JIS, where the second byte of `ソ` is that of `\`.
  static const char sjis[] = "\x83\x5C\x83\x5Cx\\";
  const table_case_t cases[] = {
    {"[^a-z]+", &nk_encoding_utf_8, utf_8, 12, {0, 12}, 7, 11},
    {"[^a-z]+", &nk_encoding_utf_8, utf_8, 12, {0, 6}, 5, 11},
    {"[^a-z]+", &nk_encoding_utf_8, utf_8, 12, {0, 3}, 1, 11},
    {"[^a-z]+", &nk_encoding_utf_8, utf_8, 12, {2, 3}, NO_MATCH, NO_MATCH},
    {"[^a-z]+",
     &nk_encoding_utf_8,
     "ab\xC3\xA9"
     "cd",
     6,
     {0, 6},
     2,
     4},
    {"[^a-z]+",
     &nk_encoding_utf_8,
     "ab\xC3\xA9"
     "cd",
     6,
     {0, 3},
     2,
     4},
    {"[^a-z]", &nk_encoding_utf_8, "abcd", 4, {0, 4}, NO_MATCH, NO_MATCH},
    {"[^a-z]", &nk_encoding_utf_8, "abcd", 4, {1, 4}, NO_MATCH, NO_MATCH},
    {"[^a-z]$", &nk_encoding_utf_8, "1ab", 3, {0, 3}, NO_MATCH, NO_MATCH},
    {"[ -@\xE3\x81\x82]", &nk_encoding_utf_8, "1\xE3\x81x\x80\x80", 6, {0, 6}, 0, 1},
    {"[ -@\xE3\x81\x82]",
     &nk_encoding_utf_8,
     "1\xE3\x81"
     "2xy",
     6,
     {0, 6},
     3,
     4},
    {"^[^a-z]", &nk_encoding_utf_8, "12\n3x", 5, {0, 5}, 3, 4},
    {"^[^a-z]", &nk_encoding_utf_8, "12\n3x", 5, {0, 2}, 0, 1},
    {"\\A[^a-z]", &nk_encoding_utf_8, "12", 2, {0, 2}, 0, 1},
    {"[^a-z]",
     &nk_encoding_iso_8859_1,
     "\xE9"
     "ab",
     3,
     {0, 3},
     0,
     1},
    {"[^a-z]", &nk_encoding_iso_8859_1, "1\xE9\xE9xy", 5, {0, 4}, 2, 3},
    {"[^a-z]", &nk_encoding_shift_jis, sjis, 6, {0, 6}, 5, 6},
    {"[^a-z]", &nk_encoding_shift_jis, sjis, 6, {0, 4}, 2, 4},
    {"[^a-z]", &nk_encoding_shift_jis, sjis, 6, {0, 1}, 0, 2},
    {"[^a-z]", &nk_encoding_shift_jis, "1\x83\x5Cxy", 5, {0, 5}, 1, 3},
    {"[^\\\\a-z]", &nk_encoding_shift_jis, "1\\\\\\x", 5, {0, 5}, 0, 1},
    {"[^a-z]",
     &nk_encoding_euc_jp,
     "a\xA4\xA2"
     "b",
     4,
     {0, 4},
     1,
     3},
    {"[^a-z]",
     &nk_encoding_euc_jp,
     "a\xA4\xA2"
     "b",
     4,
     {0, 2},
     1,
     3},
    {"[^a-z]",
     &nk_encoding_euc_jp,
     "\x8F\xA1\xA1"
     "a",
     4,
     {0, 3},
     0,
     3},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_backward_by_table(&cases[i], true, cache);
    check_backward_by_table(&cases[i], false, cache);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  nk_span_t starts;
  size_t begin;
  size_t end;
} span_case_t;

static void check_span(const span_case_t* c, bool backward, bool complete, nk_encoding_cache_t* cache) {
  nk_program_t* program = compile(c->source, nk_pattern_options_default(), cache);
  if (program == NULL) {
    return;
  }
  if (complete) {
    nk_program_complete(program);
  }
  const char* name = backward ? "nk_match_backward" : "nk_match";
  const ink_engine_t engines[] = {INK_ENGINE_AUTO, INK_ENGINE_BACKTRACK, INK_ENGINE_PIKE, INK_ENGINE_DFA};
  const uint8_t* str = (const uint8_t*)c->str;
  size_t len = strlen(c->str);
  for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = c->begin == NO_MATCH;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, engines[e]);
    nk_error_t err = backward ? ink_match_backward_by_state(&state, cache, str, len, c->starts, false, &match, &matched)
                              : ink_match_by_state(&state, cache, str, len, c->starts, false, &match, &matched);
    ink_match_state_destroy(&state);
    CHECK_EQ(err, NK_SUCCESS, "%s of /%s/", name, c->source);
    if (c->begin == NO_MATCH) {
      CHECK(
        !matched,
        "%s of /%s/ in \"%s\" from %zu to %zu (engine %zu, complete %d): no match",
        name,
        c->source,
        c->str,
        c->starts.begin,
        c->starts.end,
        e,
        complete
      );
    } else {
      CHECK(
        matched && captures[0].begin == c->begin && captures[0].end == c->end,
        "%s of /%s/ in \"%s\" from %zu to %zu (engine %zu, complete %d): (%zu, %zu)",
        name,
        c->source,
        c->str,
        c->starts.begin,
        c->starts.end,
        e,
        complete,
        c->begin,
        c->end
      );
    }
  }
  nk_program_free(program);
}

static void test_match_in_span(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const span_case_t cases[] = {
    {"ab+c", "xabbcxabc", {0, 3}, 1, 5},
    {"ab+c", "xabbcxabc", {2, 6}, 6, 9},
    {"ab+c", "abxabbc", {0, 1}, NO_MATCH, NO_MATCH},
    {"ab+c", "abxabbc", {0, 2}, NO_MATCH, NO_MATCH},
    {"ab+c", "abxabbc", {0, 3}, 3, 7},
    {"aab", "aaab", {0, 0}, NO_MATCH, NO_MATCH},
    {"aab", "aaab", {0, 1}, 1, 4},
    {"c", "abc", {0, 1}, NO_MATCH, NO_MATCH},
    {"(\\w)\\1x", "aabbx", {0, 1}, NO_MATCH, NO_MATCH},
    {"(\\w)\\1x", "aabbx", {0, 2}, 2, 5},
    {"(.)\\1\\1", "abbccc", {0, 2}, NO_MATCH, NO_MATCH},
    {"(.)\\1\\1", "abbbcccc", {0, 1}, 1, 4},
    {"ab+c", "xabbbbc", {0, 1}, 1, 7},
    {"x+y", "xxxxy", {0, 0}, 0, 5},
    {"a(?=b)", "xxab", {0, 2}, 2, 3},
    {"a(?=bc)", "abxabc", {0, 2}, NO_MATCH, NO_MATCH},
    {"a$", "aa", {0, 1}, 1, 2},
    {"a$", "aa", {0, 0}, NO_MATCH, NO_MATCH},
    {"a\\b", "aa a", {0, 1}, 1, 2},
    {"$", "ab", {0, 1}, NO_MATCH, NO_MATCH},
    {"$", "ab", {0, 2}, 2, 2},
    {"(?<=x)a", "xa", {1, 1}, 1, 2},
    {"ab+c", "xabbbbc", {1, 1}, 1, 7},
    {"b", "abc", {1, 1}, 1, 2},
    {"c", "abc", {1, 1}, NO_MATCH, NO_MATCH},
    {"x*", "abc", {3, 3}, 3, 3},
    {"a\\Kb", "xab", {0, 1}, 2, 3},
    {"c", "abc", {0, 9}, 2, 3},
    {"a", "aa", {1, 0}, NO_MATCH, NO_MATCH},
    {"\xE3\x81\x82", "\xE3\x81\x84\xE3\x81\x82", {0, 2}, NO_MATCH, NO_MATCH},
    {"\xE3\x81\x82", "\xE3\x81\x84\xE3\x81\x82", {0, 3}, 3, 6},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_span(&cases[i], false, false, cache);
    check_span(&cases[i], false, true, cache);
  }
  nk_encoding_cache_free(cache);
}

static void test_match_backward_in_span(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const span_case_t cases[] = {
    {"a", "abca", {3, 4}, 3, 4},
    {"a", "abca", {1, 2}, NO_MATCH, NO_MATCH},
    {"a", "abca", {0, 2}, 0, 1},
    {"a", "abca", {3, 9}, 3, 4},
    {"[ab]+c", "acxxbbc", {4, 7}, 5, 7},
    {"[ab]+c", "acxxbbc", {6, 7}, NO_MATCH, NO_MATCH},
    {"ab", "abxxxxxab", {2, 9}, 7, 9},
    {"ab", "abxxxxxab", {8, 9}, NO_MATCH, NO_MATCH},
    {"ab+c", "xabbbc", {0, 1}, 1, 6},
    {"ab+c", "xabbbc", {1, 1}, 1, 6},
    {"(?<=x)a", "xaa", {1, 2}, 1, 2},
    {"a(?=b)", "abab", {1, 3}, 2, 3},
    {"a$", "aa", {1, 1}, 1, 2},
    {"b", "abc", {1, 1}, 1, 2},
    {"a", "abc", {1, 1}, NO_MATCH, NO_MATCH},
    {"a", "aa", {1, 0}, NO_MATCH, NO_MATCH},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_span(&cases[i], true, false, cache);
    check_span(&cases[i], true, true, cache);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  bool backward;
  nk_span_t starts;
  size_t begin;
  size_t end;
} starts_case_t;

static void test_starts(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const starts_case_t cases[] = {
    {"x*", "abc", false, {1, 1}, 1, 1},
    {"b", "abc", false, {0, 0}, NO_MATCH, NO_MATCH},
    {"b", "abc", false, {2, 2}, NO_MATCH, NO_MATCH},
    {"\\z", "ab", false, {0, 2}, 2, 2},
    {"\\z", "ab", false, {0, 1}, NO_MATCH, NO_MATCH},
    {"x*", "ab", false, {2, 2}, 2, 2},
    {"\\Ga", "aab", false, {1, 3}, 1, 2},
    {"\\Ga", "aab", false, {2, 3}, NO_MATCH, NO_MATCH},
    {"a", "aa", false, {3, 3}, NO_MATCH, NO_MATCH},
    {"\\G", "abc", true, {0, 3}, 3, 3},
    {"a\\G", "aa", true, {0, 2}, 1, 2},
    {"a\\G", "aa", true, {0, 1}, 0, 1},
    {"\\Ga", "aab", true, {0, 2}, NO_MATCH, NO_MATCH},
    {"\\Ga", "aab", true, {0, 1}, 1, 2},
    {"x*", "abc", true, {0, 3}, 3, 3},
    {"x*", "abc", true, {1, 1}, 1, 1},
    {"b", "abc", true, {2, 2}, NO_MATCH, NO_MATCH},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const starts_case_t* c = &cases[i];
    nk_program_t* program = compile(c->source, nk_pattern_options_default(), cache);
    if (program == NULL) {
      continue;
    }
    const char* name = c->backward ? "nk_match_backward" : "nk_match";
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = c->begin == NO_MATCH;
    nk_error_t err =
      (c->backward ? nk_match_backward : nk_match)(program, NULL, cache, str, len, c->starts, false, &match, &matched);
    CHECK_EQ(err, NK_SUCCESS, "%s of /%s/", name, c->source);
    CHECK_EQ(
      matched,
      c->begin != NO_MATCH,
      "%s of /%s/ from %zu to %zu",
      name,
      c->source,
      c->starts.begin,
      c->starts.end
    );
    if (matched && c->begin != NO_MATCH) {
      CHECK(
        captures[0].begin == c->begin && captures[0].end == c->end,
        "%s of /%s/ from %zu to %zu: (%zu, %zu)",
        name,
        c->source,
        c->starts.begin,
        c->starts.end,
        c->begin,
        c->end
      );
    }
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

static void test_match_null(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program = cache != NULL ? compile("(a)(b)?", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL) {
    const uint8_t str[] = "xxab";
    bool matched = false;
    CHECK_EQ(nk_match(program, NULL, cache, str, 4, (nk_span_t){0, 4}, false, NULL, &matched), NK_SUCCESS, "from 0");
    CHECK(matched, "a match from 0");
    CHECK_EQ(nk_match(program, NULL, cache, str, 4, (nk_span_t){3, 4}, false, NULL, &matched), NK_SUCCESS, "from 3");
    CHECK(!matched, "no match from 3");
    matched = false;
    CHECK_EQ(nk_match(program, NULL, cache, str, 4, (nk_span_t){2, 2}, true, NULL, &matched), NK_SUCCESS, "at 2");
    CHECK(matched, "a match at 2");
    CHECK_EQ(
      nk_match_backward(program, NULL, cache, str, 4, (nk_span_t){0, 2}, false, NULL, &matched),
      NK_SUCCESS,
      "backward from 2"
    );
    CHECK(matched, "a match backward from 2");
    CHECK_EQ(
      nk_match_backward(program, NULL, cache, str, 4, (nk_span_t){0, 1}, false, NULL, &matched),
      NK_SUCCESS,
      "backward from 1"
    );
    CHECK(!matched, "no match backward from 1");
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  nk_span_t starts;
  bool whole_match_only;
  size_t num_matches;
  size_t ranges[MAX_MATCHES][2];
} iter_case_t;

static void test_iterator(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const iter_case_t cases[] = {
    {"a", "aaaa", {1, 2}, false, 2, {{1, 2}, {2, 3}}},
    {"x*", "abc", {1, 2}, false, 2, {{1, 1}, {2, 2}}},
    {"x*", "abc", {3, 3}, false, 1, {{3, 3}}},
    {"x*", "abc", {0, 9}, false, 4, {{0, 0}, {1, 1}, {2, 2}, {3, 3}}},
    {"a\\K", "aaa", {0, 1}, false, 2, {{1, 1}, {2, 2}}},
    {"a\\K", "aaa", {0, 3}, true, 3, {{1, 1}, {2, 2}, {3, 3}}},
    {"(a)?\\K", "aa", {0, 2}, true, 2, {{1, 1}, {2, 2}}},
    {"(a)|", "bab", {0, 3}, true, 4, {{0, 0}, {1, 2}, {2, 2}, {3, 3}}},
    {"\\Ga", "aab", {1, 3}, false, 1, {{1, 2}}},
    {"\\Ga", "aaab", {0, 1}, false, 2, {{0, 1}, {1, 2}}},
    {"\\G", "ab", {1, 2}, false, 1, {{1, 1}}},
    {"a", "aa", {2, 1}, false, 0, {{0}}},
    {"a", "aaxa", {0, 4}, true, 3, {{0, 1}, {1, 2}, {3, 4}}},
    {"x*", "\xE3\x81\x82\xE3\x81\x84", {0, 6}, false, 3, {{0, 0}, {3, 3}, {6, 6}}},
    {"x*", "\xE3\x81\x82\xE3\x81\x84", {0, 6}, true, 3, {{0, 0}, {3, 3}, {6, 6}}},
    {"a?", "ab", {0, 2}, false, 3, {{0, 1}, {1, 1}, {2, 2}}},
    {"a?", "ab", {0, 2}, true, 3, {{0, 1}, {1, 1}, {2, 2}}},
    {"a\\K|", "aa", {0, 2}, false, 2, {{1, 1}, {2, 2}}},
    {"a\\K|", "aa", {0, 2}, true, 2, {{1, 1}, {2, 2}}},
    {"\\Ga", "aaab", {0, 4}, true, 3, {{0, 1}, {1, 2}, {2, 3}}},
    {"\\G", "ab", {1, 2}, true, 1, {{1, 1}}},
  };
  for (size_t i = 0; i < 2 * sizeof(cases) / sizeof(cases[0]); i++) {
    const iter_case_t* c = &cases[i / 2];
    nk_pattern_options_t options = nk_pattern_options_default();
    options.match_options.upgrade_len = i % 2 == 0 ? SIZE_MAX : 0;
    nk_program_t* program = compile(c->source, options, cache);
    if (program == NULL) {
      continue;
    }
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    const uint8_t* str = (const uint8_t*)c->str;
    nk_match_iter_t iter;
    nk_match_iter_init(&iter, program, NULL, cache, str, strlen(c->str), c->starts, c->whole_match_only);
    nk_error_t err = nk_match_iter_next(&iter, &match, &matched);
    size_t found = 0;
    while (err == NK_SUCCESS && matched && found < MAX_MATCHES) {
      if (found < c->num_matches) {
        CHECK(
          captures[0].begin == c->ranges[found][0] && captures[0].end == c->ranges[found][1],
          "/%s/ from %zu to %zu: the match %zu",
          c->source,
          c->starts.begin,
          c->starts.end,
          found
        );
      }
      found++;
      err = nk_match_iter_next(&iter, &match, &matched);
    }
    CHECK_EQ(err, NK_SUCCESS, "/%s/", c->source);
    CHECK_EQ(found, c->num_matches, "/%s/ from %zu to %zu: the matches", c->source, c->starts.begin, c->starts.end);
    CHECK_EQ(nk_match_iter_next(&iter, &match, &matched), NK_SUCCESS, "/%s/ after the last match", c->source);
    CHECK(!matched, "/%s/: no match after the last one", c->source);
    nk_match_iter_destroy(&iter);
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  bool fast_compile;
  ink_engine_t engine;
  matching_kind_t kind;
  const char* str;
  size_t pos;
  size_t begin;
  size_t end;
  uint32_t engines_used;
  bool extra;
} extra_case_t;

#define ENGINE_BIT(engine) (UINT32_C(1) << (engine))

static void test_extra_when_needed(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const extra_case_t cases[] = {
    {"a[bc]+d", false, INK_ENGINE_AUTO, BY_SEARCH, "xxabcbd", 0, 2, 7, ENGINE_BIT(INK_ENGINE_DFA), false},
    {"a[bc]+d", false, INK_ENGINE_AUTO, BY_SEARCH, "xxabcbx", 0, NO_MATCH, NO_MATCH, ENGINE_BIT(INK_ENGINE_DFA), false},
    {"(a|b)+c", true, INK_ENGINE_AUTO, BY_SEARCH, "xxabc", 0, 2, 5, ENGINE_BIT(INK_ENGINE_BACKTRACK), false},
    {"(a|b)+c", true, INK_ENGINE_AUTO, BY_MATCH_AT, "xxabc", 2, 2, 5, ENGINE_BIT(INK_ENGINE_BACKTRACK), false},
    {"\\A(?:a++|a)*b",
     false,
     INK_ENGINE_AUTO,
     BY_SEARCH,
     "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
     0,
     NO_MATCH,
     NO_MATCH,
     ENGINE_BIT(INK_ENGINE_BACKTRACK),
     true},
    {"(?~abc)", false, INK_ENGINE_AUTO, BY_SEARCH, "xxabcx", 0, 0, 4, ENGINE_BIT(INK_ENGINE_BACKTRACK), true},
    {"(a|b)*c", false, INK_ENGINE_PIKE, BY_SEARCH, "xabc", 0, 1, 4, ENGINE_BIT(INK_ENGINE_PIKE), false},
    {"\\X", false, INK_ENGINE_AUTO, BY_SEARCH, "a\xCC\x81z", 0, 0, 3, 0, true},
    {"ab", false, INK_ENGINE_AUTO, BY_SEARCH_BACKWARD, "abxab", 5, 3, 5, 0, false},
    {"(.)\\1", false, INK_ENGINE_AUTO, BY_SEARCH_BACKWARD, "aabcd", 5, 0, 2, ENGINE_BIT(INK_ENGINE_BACKTRACK), false},
    {"[^a-z]+", false, INK_ENGINE_AUTO, BY_SEARCH_BACKWARD, "ab12c", 5, 3, 4, ENGINE_BIT(INK_ENGINE_BACKTRACK), false},
    {"[^a-z]+", false, INK_ENGINE_AUTO, BY_SEARCH_BACKWARD, "12abc", 5, 1, 2, ENGINE_BIT(INK_ENGINE_BACKTRACK), false},
    {"[^a-z]*[0-9]", false, INK_ENGINE_AUTO, BY_SEARCH_BACKWARD, "ab12c", 5, 3, 4, ENGINE_BIT(INK_ENGINE_DFA), false},
    {"[^a-z]*[0-9]", false, INK_ENGINE_AUTO, BY_SEARCH_BACKWARD, "12abc", 5, 1, 2, ENGINE_BIT(INK_ENGINE_DFA), false},
    {"([^a-z])+",
     false,
     INK_ENGINE_AUTO,
     BY_SEARCH_BACKWARD,
     "ab12c",
     5,
     3,
     4,
     ENGINE_BIT(INK_ENGINE_BACKTRACK),
     false},
    {"[^a-z]+\\K",
     false,
     INK_ENGINE_AUTO,
     BY_SEARCH_BACKWARD,
     "ab12c",
     5,
     4,
     4,
     ENGINE_BIT(INK_ENGINE_BACKTRACK),
     false},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const extra_case_t* c = &cases[i];
    nk_pattern_options_t options = nk_pattern_options_default();
    options.match_options.upgrade_len = c->fast_compile ? SIZE_MAX : 0;
    options.match_options.upgrade_ticks = c->fast_compile ? SIZE_MAX : 0;
    nk_program_t* program = compile(c->source, options, cache);
    if (program == NULL) {
      continue;
    }
    CHECK(ink_program_body(program)->fast_compile == c->fast_compile, "the compile of %s", c->source);
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, c->engine);
    nk_error_t err = match_by(c->kind, &state, cache, str, len, c->pos, &match, &matched);
    CHECK_EQ(err, NK_SUCCESS, "%s of /%s/", matching_kind_names[c->kind], c->source);
    CHECK_EQ(matched, c->begin != NO_MATCH, "%s of /%s/: a match", matching_kind_names[c->kind], c->source);
    if (matched && c->begin != NO_MATCH) {
      CHECK(
        captures[0].begin == c->begin && captures[0].end == c->end,
        "%s of /%s/: %zu to %zu",
        matching_kind_names[c->kind],
        c->source,
        captures[0].begin,
        captures[0].end
      );
    }
    CHECK_EQ(ink_match_state_engines_used(&state), c->engines_used, "the engines of /%s/", c->source);
    CHECK_EQ(state.extra != NULL, c->extra, "the extra part of /%s/", c->source);
    ink_match_state_destroy(&state);
    if (c->kind == BY_SEARCH) {
      matched = c->begin == NO_MATCH;
      ink_match_state_init(&state, program, NULL);
      ink_match_state_set_engine(&state, c->engine);
      err = ink_match_by_state(&state, cache, str, len, (nk_span_t){c->pos, len}, false, NULL, &matched);
      CHECK_EQ(err, NK_SUCCESS, "nk_match without a match of /%s/", c->source);
      CHECK_EQ(matched, c->begin != NO_MATCH, "nk_match without a match of /%s/: a match", c->source);
      CHECK(state.extra == NULL || c->extra, "the extra part of /%s/ without a match", c->source);
      ink_match_state_destroy(&state);
    }
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

static nk_program_t*
compile_in(const char* source, size_t source_len, const nk_encoding_t* enc, bool fast, nk_encoding_cache_t* cache) {
  nk_pattern_options_t options = nk_pattern_options_default();
  options.fixed_encoding = true;
  options.match_options.upgrade_len = fast ? SIZE_MAX : 0;
  options.match_options.upgrade_ticks = fast ? SIZE_MAX : 0;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  nk_error_t err = nk_pattern_new((const uint8_t*)source, source_len, enc, options, cache, NULL, &pattern, &program);
  if (err == NK_SUCCESS) {
    err = first_program(pattern, enc, cache, &program);
  }
  nk_pattern_free(pattern);
  CHECK_EQ(err, NK_SUCCESS, "the pattern /%s/", source);
  return err == NK_SUCCESS ? program : NULL;
}

typedef struct {
  const char* source;
  bool whole_match_only;
  const char* str;
  ink_search_method_t method;
  size_t begin;
  size_t end;
  size_t group[2];
} first_try_case_t;

static void test_groups_after_the_first_try(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const first_try_case_t cases[] = {
    {"([a-c])\\d", false, "ab1", INK_SEARCH_BY_ENGINES, 1, 3, {1, 2}},
    {"([a-c])\\d", false, "ab", INK_SEARCH_BY_ENGINES, NO_MATCH, NO_MATCH, {0}},
    {"([a-c])\\d", false, "a1", INK_SEARCH_BY_ENGINES, 0, 2, {0, 1}},
    {"(\\d+)x", false, "12y34x", INK_SEARCH_BEFORE_NEEDLE, 3, 6, {3, 5}},
    {"(\\w+)c\\d", false, "abc abc1", INK_SEARCH_BEFORE_NEEDLE, 4, 8, {4, 6}},
    {"(\\w+)c\\d", false, "abc abc", INK_SEARCH_BEFORE_NEEDLE, NO_MATCH, NO_MATCH, {0}},
    {"[a-c]\\K\\d", true, "ab1", INK_SEARCH_BY_ENGINES, 2, 3, {0}},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const first_try_case_t* c = &cases[i];
    nk_program_t* program = compile_in(c->source, strlen(c->source), &nk_encoding_utf_8, false, cache);
    if (program == NULL) {
      continue;
    }
    CHECK_EQ(ink_program_body(program)->search_method, c->method, "the search of /%s/", c->source);
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = c->begin == NO_MATCH;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    nk_error_t err =
      ink_match_by_state(&state, cache, str, len, (nk_span_t){0, len}, c->whole_match_only, &match, &matched);
    CHECK_EQ(err, NK_SUCCESS, "nk_match of /%s/", c->source);
    CHECK((ink_match_state_engines_used(&state) & ENGINE_BIT(INK_ENGINE_DFA)) != 0, "the DFA for /%s/", c->source);
    ink_match_state_destroy(&state);
    if (c->begin == NO_MATCH) {
      CHECK(!matched, "/%s/ in %s: no match", c->source, c->str);
    } else {
      CHECK(
        matched && captures[0].begin == c->begin && captures[0].end == c->end,
        "/%s/ in %s: (%zu, %zu)",
        c->source,
        c->str,
        c->begin,
        c->end
      );
      CHECK(
        c->whole_match_only || (captures[1].begin == c->group[0] && captures[1].end == c->group[1]),
        "/%s/ in %s: the group",
        c->source,
        c->str
      );
    }
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  size_t pos;
  size_t begin;
  size_t end;
} short_case_t;

static void test_match_at_in_a_short_string(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const short_case_t cases[] = {
    {"a[bc]+d", "", 0, NO_MATCH, NO_MATCH},
    {"a[bc]+d", "ab", 0, NO_MATCH, NO_MATCH},
    {"a[bc]+d", "ab", 2, NO_MATCH, NO_MATCH},
    {"(a|b)+c", "", 0, NO_MATCH, NO_MATCH},
    {"(a|b)+c", "a", 0, NO_MATCH, NO_MATCH},
    {"(a*)", "", 0, 0, 0},
    {"(a*)b?", "x", 1, 1, 1},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const short_case_t* c = &cases[i];
    nk_program_t* program = compile_in(c->source, strlen(c->source), &nk_encoding_utf_8, false, cache);
    if (program == NULL) {
      continue;
    }
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    for (int with_match = 0; with_match < 2; with_match++) {
      nk_span_t captures[2];
      nk_match_t match = {.captures = captures, .tried_at = 0};
      bool matched = c->begin == NO_MATCH;
      ink_match_state_t state;
      ink_match_state_init(&state, program, NULL);
      nk_error_t err = ink_match_by_state(
        &state,
        cache,
        str,
        len,
        (nk_span_t){c->pos, c->pos},
        false,
        with_match != 0 ? &match : NULL,
        &matched
      );
      CHECK_EQ(err, NK_SUCCESS, "/%s/ at %zu in \"%s\"", c->source, c->pos, c->str);
      CHECK_EQ(
        matched,
        c->begin != NO_MATCH,
        "/%s/ at %zu in \"%s\" (%d): a match",
        c->source,
        c->pos,
        c->str,
        with_match
      );
      if (with_match != 0 && matched && c->begin != NO_MATCH) {
        CHECK(
          captures[0].begin == c->begin && captures[0].end == c->end,
          "/%s/ at %zu in \"%s\": (%zu, %zu)",
          c->source,
          c->pos,
          c->str,
          captures[0].begin,
          captures[0].end
        );
      }
      if (c->begin == NO_MATCH) {
        CHECK_EQ(
          ink_match_state_engines_used(&state),
          0,
          "the engines of /%s/ at %zu in \"%s\" (%d)",
          c->source,
          c->pos,
          c->str,
          with_match
        );
      }
      ink_match_state_destroy(&state);
    }
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  bool one_pass;
  size_t num_matches;
  size_t ranges[2][4];
  uint32_t engines_used;
} vm_first_case_t;

// `engines_used` is of the search after the last match, which finds none.
static void test_virtual_machine_first_for_groups(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const uint32_t dfa = ENGINE_BIT(INK_ENGINE_DFA);
  const uint32_t dfa_and_vm = ENGINE_BIT(INK_ENGINE_DFA) | ENGINE_BIT(INK_ENGINE_BACKTRACK);
  const vm_first_case_t cases[] = {
    {"(\\w+)(\\d)", "abc d", false, 0, {{0}}, dfa},
    {"(\\w+)(\\d)", "ab1 cd", false, 1, {{0, 3, 0, 2}}, dfa_and_vm},
    {"(\\w+)(\\d)", "a1 bcd", false, 1, {{0, 2, 0, 1}}, dfa_and_vm},
    {"(\\w+)(\\d)", " ab", false, 0, {{0}}, dfa_and_vm},
    {"([a-c])(\\d+)[a-c]", "xa12z d", true, 0, {{0}}, dfa_and_vm},
    {"([a-c])(\\d+)[a-c]", "xa1a b23c", true, 2, {{1, 4, 1, 2}, {5, 9, 5, 6}}, dfa},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const vm_first_case_t* c = &cases[i];
    nk_program_t* program = compile_in(c->source, strlen(c->source), &nk_encoding_utf_8, false, cache);
    if (program == NULL) {
      continue;
    }
    CHECK_EQ(ink_program_body(program)->one_pass, c->one_pass, "/%s/ as one-pass", c->source);
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    nk_span_t captures[3];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    nk_match_iter_t iter;
    nk_match_iter_init(&iter, program, NULL, cache, str, len, (nk_span_t){0, len}, false);
    size_t found = 0;
    nk_error_t err = nk_match_iter_next(&iter, &match, &matched);
    while (err == NK_SUCCESS && matched && found < 2) {
      const size_t* r = c->ranges[found];
      CHECK(
        found < c->num_matches && captures[0].begin == r[0] && captures[0].end == r[1] && captures[1].begin == r[2] &&
          captures[1].end == r[3],
        "/%s/ in \"%s\": the match %zu",
        c->source,
        c->str,
        found
      );
      found++;
      err = nk_match_iter_next(&iter, &match, &matched);
    }
    CHECK_EQ(err, NK_SUCCESS, "/%s/ in \"%s\"", c->source, c->str);
    CHECK_EQ(found, c->num_matches, "/%s/ in \"%s\": the matches", c->source, c->str);
    CHECK_EQ(
      ink_match_state_engines_used(ink_match_iter_state(&iter)),
      c->engines_used,
      "the engines of /%s/ in \"%s\" after the last match",
      c->source,
      c->str
    );
    nk_match_iter_destroy(&iter);
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* str;
  size_t start;
  size_t begin;
  size_t end;
} alternating_search_t;

static void test_searches_from_alternating_contexts(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const struct {
    const char* source;
    alternating_search_t searches[2];
  } cases[] = {
    {"\\ba+b", {{"xab ab", 1, 4, 6}, {"xab ab", 4, 4, 6}}},
    {"\\ba+b", {{" ac ab", 0, 4, 6}, {"xab ab", 0, 4, 6}}},
    {"(?:^|c)a+b", {{"xab\nab", 0, 4, 6}, {"ab\nab", 3, 3, 5}}},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile_in(cases[i].source, strlen(cases[i].source), &nk_encoding_utf_8, false, cache);
    if (program == NULL) {
      continue;
    }
    for (size_t k = 0; k < 8; k++) {
      const alternating_search_t* c = &cases[i].searches[k / 2 % 2];
      size_t len = strlen(c->str);
      nk_span_t captures[1] = {{NK_UNSET, NK_UNSET}};
      nk_match_t match = {.captures = captures, .tried_at = 0};
      bool matched = false;
      nk_error_t err =
        nk_match(program, NULL, cache, (const uint8_t*)c->str, len, (nk_span_t){c->start, len}, true, &match, &matched);
      CHECK_EQ(err, NK_SUCCESS, "/%s/ in \"%s\" from %zu (%zu)", cases[i].source, c->str, c->start, k);
      CHECK(
        matched && captures[0].begin == c->begin && captures[0].end == c->end,
        "/%s/ in \"%s\" from %zu (%zu): %d (%zu, %zu)",
        cases[i].source,
        c->str,
        c->start,
        k,
        matched,
        captures[0].begin,
        captures[0].end
      );
    }
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

#undef ENGINE_BIT

typedef struct {
  const char* source;
  size_t source_len;
  const nk_encoding_t* enc;
  const char* str;
  size_t len;
  bool literal;
  size_t num_matches;
  size_t ranges[MAX_MATCHES][2];
  size_t last[2];
} set_case_t;

static void check_set(const set_case_t* c, bool fast, nk_encoding_cache_t* cache) {
  nk_program_t* program = compile_in(c->source, c->source_len, c->enc, fast, cache);
  if (program == NULL) {
    return;
  }
  CHECK_EQ(
    ink_program_body(program)->search_method == INK_SEARCH_LITERAL,
    c->literal,
    "/%s/ (fast compile %d) as a literal",
    c->source,
    fast
  );
  const uint8_t* str = (const uint8_t*)c->str;
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = c->num_matches == 0;
  CHECK_EQ(
    nk_match(program, NULL, cache, str, c->len, (nk_span_t){0, c->len}, false, &match, &matched),
    NK_SUCCESS,
    "nk_match"
  );
  CHECK_EQ(matched, c->num_matches > 0, "/%s/ (fast compile %d): a match", c->source, fast);
  if (matched && c->num_matches > 0) {
    CHECK(
      captures[0].begin == c->ranges[0][0] && captures[0].end == c->ranges[0][1],
      "/%s/ (fast compile %d): the match",
      c->source,
      fast
    );
  }
  for (int whole = 0; whole < 2; whole++) {
    nk_match_iter_t iter;
    nk_match_iter_init(&iter, program, NULL, cache, str, c->len, (nk_span_t){0, c->len}, whole != 0);
    nk_error_t err = nk_match_iter_next(&iter, &match, &matched);
    size_t found = 0;
    while (err == NK_SUCCESS && matched && found < MAX_MATCHES) {
      if (found < c->num_matches) {
        CHECK(
          captures[0].begin == c->ranges[found][0] && captures[0].end == c->ranges[found][1],
          "/%s/ (fast compile %d, whole match %d): the match %zu",
          c->source,
          fast,
          whole,
          found
        );
      }
      found++;
      err = nk_match_iter_next(&iter, &match, &matched);
    }
    nk_match_iter_destroy(&iter);
    CHECK_EQ(err, NK_SUCCESS, "/%s/: the iterator", c->source);
    CHECK_EQ(found, c->num_matches, "/%s/ (fast compile %d, whole match %d): the matches", c->source, fast, whole);
  }
  matched = c->last[0] == NO_MATCH;
  CHECK_EQ(
    nk_match_backward(program, NULL, cache, str, c->len, (nk_span_t){0, c->len}, false, &match, &matched),
    NK_SUCCESS,
    "nk_match_backward"
  );
  if (c->last[0] == NO_MATCH) {
    CHECK(!matched, "/%s/ (fast compile %d): no match backward", c->source, fast);
  } else {
    CHECK(
      matched && captures[0].begin == c->last[0] && captures[0].end == c->last[1],
      "/%s/ (fast compile %d): the match backward",
      c->source,
      fast
    );
  }
  nk_program_free(program);
}

typedef struct {
  const char* source;
  const nk_encoding_t* enc;
  matching_kind_t kind;
  const char* str;
  size_t len;
  size_t pos;
  size_t begin;
  size_t end;
} set_at_case_t;

static void check_set_at(const set_at_case_t* c, bool fast, nk_encoding_cache_t* cache) {
  nk_program_t* program = compile_in(c->source, strlen(c->source), c->enc, fast, cache);
  if (program == NULL) {
    return;
  }
  const char* name = matching_kind_names[c->kind];
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = c->begin == NO_MATCH;
  nk_error_t err = match_once(c->kind, program, NULL, cache, (const uint8_t*)c->str, c->len, c->pos, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "%s of /%s/", name, c->source);
  if (c->begin == NO_MATCH) {
    CHECK(!matched, "%s of /%s/ from %zu (fast compile %d): no match", name, c->source, c->pos, fast);
  } else {
    CHECK(
      matched && captures[0].begin == c->begin && captures[0].end == c->end,
      "%s of /%s/ from %zu (fast compile %d): (%zu, %zu)",
      name,
      c->source,
      c->pos,
      fast,
      c->begin,
      c->end
    );
  }
  nk_program_free(program);
}

static void test_ascii_sets_as_literals(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const set_case_t cases[] = {
    {"[a-c]", 5, &nk_encoding_utf_8, "axbc", 4, true, 3, {{0, 1}, {2, 3}, {3, 4}}, {3, 4}},
    {"[a-c]+", 6, &nk_encoding_utf_8, "abxbc", 5, true, 2, {{0, 2}, {3, 5}}, {4, 5}},
    {"\\d+", 3, &nk_encoding_utf_8, "12a345", 6, true, 2, {{0, 2}, {3, 6}}, {5, 6}},
    {"[a-c]+", 6, &nk_encoding_utf_8, "xyz", 3, true, 0, {{0}}, {NO_MATCH, NO_MATCH}},
    {"(?i)[a-c]+", 10, &nk_encoding_utf_8, "xAbCx", 5, true, 1, {{1, 4}}, {3, 4}},
    // The set has U+212A KELVIN SIGN, which folds to `k`.
    {"(?i)[j-l]+", 10, &nk_encoding_utf_8, "x\xE2\x84\xAAk", 5, false, 1, {{1, 5}}, {4, 5}},
    {"[a-c\xC3\xA9]+",
     8,
     &nk_encoding_utf_8,
     "x\xC3\xA9"
     "ab",
     5,
     false,
     1,
     {{1, 5}},
     {4, 5}},
    {"[a-c]+",
     6,
     &nk_encoding_utf_8,
     "\xE3"
     "ab\xE3\x81\x82"
     "c",
     7,
     true,
     2,
     {{1, 3}, {6, 7}},
     {6, 7}},
    {"[a-c][ab]*", 10, &nk_encoding_utf_8, "xcabc", 5, false, 2, {{1, 4}, {4, 5}}, {4, 5}},
    {"[a-c]+?", 7, &nk_encoding_utf_8, "abc", 3, false, 3, {{0, 1}, {1, 2}, {2, 3}}, {2, 3}},
    {"[a-c]+",
     6,
     &nk_encoding_ascii_8bit,
     "\xE1"
     "ab",
     3,
     true,
     1,
     {{1, 3}},
     {2, 3}},
    // `ソ` is 0x83 0x5C in Shift_JIS, whose second byte is that of `\`.
    {"[\\\\x]+", 6, &nk_encoding_shift_jis, "\x83\x5C\\x\x83\x5C", 6, true, 1, {{2, 4}}, {3, 4}},
    {"\\d+",
     3,
     &nk_encoding_euc_jp,
     "1\xA4\xA2"
     "23",
     5,
     true,
     2,
     {{0, 1}, {3, 5}},
     {4, 5}},
    // U+0080 is 0x81 0x30 0x81 0x30 in GB18030, whose second and fourth bytes are those of `0`.
    {"\\d+",
     3,
     &nk_encoding_gb18030,
     "\x81\x30\x81\x30"
     "7",
     5,
     true,
     1,
     {{4, 5}},
     {4, 5}},
    {"[\0a\0-\0c\0]\0+\0", 12, &nk_encoding_utf_16le, "x\0a\0b\0x\0c\0", 10, false, 2, {{2, 6}, {8, 10}}, {8, 10}},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_set(&cases[i], true, cache);
    check_set(&cases[i], false, cache);
  }
  const set_at_case_t at_cases[] = {
    {"[a-c]+", &nk_encoding_utf_8, BY_MATCH_AT, "xabcx", 5, 1, 1, 4},
    {"[a-c]+", &nk_encoding_utf_8, BY_MATCH_AT, "xabcx", 5, 0, NO_MATCH, NO_MATCH},
    {"[a-c]+", &nk_encoding_utf_8, BY_MATCH_AT, "xabcx", 5, 3, 3, 4},
    {"[a-c]+", &nk_encoding_utf_8, BY_MATCH_AT, "xabcx", 5, 5, NO_MATCH, NO_MATCH},
    {"[a-c]", &nk_encoding_utf_8, BY_MATCH_AT, "xabcx", 5, 2, 2, 3},
    {"ab", &nk_encoding_utf_8, BY_MATCH_AT, "xab", 3, 1, 1, 3},
    {"ab", &nk_encoding_utf_8, BY_MATCH_AT, "xab", 3, 2, NO_MATCH, NO_MATCH},
    {"\xC3\xA9",
     &nk_encoding_utf_8,
     BY_MATCH_AT,
     "\xC3\xA9"
     "a",
     3,
     0,
     0,
     2},
    {"\\d+",
     &nk_encoding_gb18030,
     BY_MATCH_AT,
     "\x81\x30\x81\x30"
     "12",
     6,
     4,
     4,
     6},
    {"\\\\", &nk_encoding_shift_jis, BY_MATCH_AT, "\x83\x5C\\", 3, 2, 2, 3},
    {"[\\\\x]+", &nk_encoding_shift_jis, BY_MATCH_AT, "\x83\x5C\\x", 4, 2, 2, 4},
    {"[a-c]+", &nk_encoding_utf_8, BY_SEARCH, "abxbc", 5, 1, 1, 2},
    {"[a-c]+", &nk_encoding_utf_8, BY_SEARCH, "abxbc", 5, 2, 3, 5},
    {"[a-c]+", &nk_encoding_utf_8, BY_SEARCH_BACKWARD, "abxbc", 5, 3, 3, 5},
    {"[a-c]+", &nk_encoding_utf_8, BY_SEARCH_BACKWARD, "abxbc", 5, 2, 1, 2},
    {"[\\\\x]+", &nk_encoding_shift_jis, BY_SEARCH_BACKWARD, "\x83\x5C\\x\x83\x5C", 6, 2, 2, 4},
    {"[\\\\x]+", &nk_encoding_shift_jis, BY_SEARCH_BACKWARD, "\x83\x5C\\x\x83\x5C", 6, 1, NO_MATCH, NO_MATCH},
    {"\\d+",
     &nk_encoding_gb18030,
     BY_SEARCH_BACKWARD,
     "\x81\x30\x81\x30"
     "7",
     5,
     3,
     NO_MATCH,
     NO_MATCH},
  };
  for (size_t i = 0; i < sizeof(at_cases) / sizeof(at_cases[0]); i++) {
    check_set_at(&at_cases[i], true, cache);
    check_set_at(&at_cases[i], false, cache);
  }
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  size_t source_len;
  const nk_encoding_t* enc;
  const char* str;
  size_t len;
  nk_span_t first;
  nk_span_t last;
  size_t at;
  size_t at_end;
  size_t num_matches;
  /** That of a prefix with no match. */
  size_t short_len;
} literal_case_t;

static bool same_span(nk_error_t err, bool matched, nk_span_t found, nk_span_t expected) {
  return err == NK_SUCCESS && matched && found.begin == expected.begin && found.end == expected.end;
}

static void begin_literal_state(ink_match_state_t* state, ink_engine_t engine, bool memo) {
  ink_match_state_set_engine(state, engine);
  ink_match_state_set_memo_mode(state, memo ? INK_MEMO_ALWAYS : INK_MEMO_AUTO);
}

static size_t literal_wrong_by_engine(
  const nk_program_t* program,
  const nk_match_settings_t* settings,
  nk_encoding_cache_t* cache,
  const literal_case_t* c,
  ink_engine_t engine,
  bool memo
) {
  const uint8_t* str = (const uint8_t*)c->str;
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  size_t wrong = 0;
  for (int whole = 0; whole < 2; whole++) {
    ink_match_state_t state;
    ink_match_state_init(&state, program, settings);
    begin_literal_state(&state, engine, memo);
    nk_error_t err = ink_match_by_state(&state, cache, str, c->len, (nk_span_t){0, c->len}, whole, &match, &matched);
    wrong += !same_span(err, matched, captures[0], c->first);
    err = ink_match_by_state(&state, cache, str, c->len, (nk_span_t){c->at, c->at}, whole, &match, &matched);
    wrong += !same_span(err, matched, captures[0], (nk_span_t){c->at, c->at_end});
    err = ink_match_by_state(&state, cache, str, c->short_len, (nk_span_t){0, c->short_len}, whole, &match, &matched);
    wrong += err != NK_SUCCESS || matched;
    ink_match_state_destroy(&state);
    ink_match_state_init(&state, program, settings);
    begin_literal_state(&state, engine, memo);
    err = ink_match_backward_by_state(&state, cache, str, c->len, (nk_span_t){0, c->len}, whole, &match, &matched);
    wrong += !same_span(err, matched, captures[0], c->last);
    ink_match_state_destroy(&state);
    nk_match_iter_t iter;
    nk_match_iter_init(&iter, program, settings, cache, str, c->len, (nk_span_t){0, c->len}, whole);
    begin_literal_state(ink_match_iter_state(&iter), engine, memo);
    err = nk_match_iter_next(&iter, &match, &matched);
    wrong += !same_span(err, matched, captures[0], c->first);
    size_t found = 0;
    while (err == NK_SUCCESS && matched && found <= c->num_matches) {
      found++;
      err = nk_match_iter_next(&iter, &match, &matched);
    }
    nk_match_iter_destroy(&iter);
    wrong += err != NK_SUCCESS || found != c->num_matches;
  }
  return wrong;
}

static size_t literal_wrong(
  const nk_program_t* program,
  const nk_match_settings_t* settings,
  nk_encoding_cache_t* cache,
  const literal_case_t* c
) {
  static const ink_engine_t engines[] = {INK_ENGINE_AUTO, INK_ENGINE_BACKTRACK, INK_ENGINE_PIKE, INK_ENGINE_DFA};
  const uint8_t* str = (const uint8_t*)c->str;
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  size_t wrong = 0;
  for (int whole = 0; whole < 2; whole++) {
    nk_error_t err = nk_match(program, settings, cache, str, c->len, (nk_span_t){0, c->len}, whole, &match, &matched);
    wrong += !same_span(err, matched, captures[0], c->first);
    err = nk_match(program, settings, cache, str, c->len, (nk_span_t){c->at, c->at}, whole, &match, &matched);
    wrong += !same_span(err, matched, captures[0], (nk_span_t){c->at, c->at_end});
    err = nk_match(program, settings, cache, str, c->short_len, (nk_span_t){0, c->short_len}, whole, &match, &matched);
    wrong += err != NK_SUCCESS || matched;
    err = nk_match_backward(program, settings, cache, str, c->len, (nk_span_t){0, c->len}, whole, &match, &matched);
    wrong += !same_span(err, matched, captures[0], c->last);
  }
  for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
    wrong += literal_wrong_by_engine(program, settings, cache, c, engines[e], false);
    wrong += literal_wrong_by_engine(program, settings, cache, c, engines[e], true);
  }
  return wrong;
}

static bool same_prefilter(const ink_prefilter_t* a, const ink_prefilter_t* b) {
  return a->kind == b->kind && a->str == b->str && a->offset == b->offset && a->offset2 == b->offset2 &&
         a->min_distance == b->min_distance && a->max_distance == b->max_distance && a->flags == b->flags &&
         a->head == b->head && a->min_len == b->min_len && a->max_to_end == b->max_to_end &&
         a->max_reach == b->max_reach;
}

// With `string`, the fast compile has the prefilter of the full compile.
static void check_stateless_literal(
  const literal_case_t* c,
  bool string,
  const nk_match_settings_t* settings,
  nk_encoding_cache_t* cache
) {
  nk_program_t* full = compile_in(c->source, c->source_len, c->enc, false, cache);
  nk_program_t* program = compile_in(c->source, c->source_len, c->enc, true, cache);
  if (full != NULL) {
    CHECK_EQ(literal_wrong(full, settings, cache, c), 0, "/%s/ by the full compile: the wrong matches", c->source);
    CHECK(nk_program_linear_time(full), "/%s/ by the full compile: linear", c->source);
  }
  if (full != NULL && program != NULL && string) {
    const ink_program_body_t* by_full = ink_program_body(full);
    const ink_program_body_t* by_fast = ink_program_body(program);
    CHECK(
      by_full->search_method == INK_SEARCH_LITERAL && by_fast->search_method == INK_SEARCH_LITERAL &&
        same_prefilter(&by_full->prefilter, &by_fast->prefilter),
      "/%s/: the prefilter and the search of the full compile",
      c->source
    );
  }
  nk_program_free(full);
  if (program == NULL) {
    return;
  }
  const ink_program_body_t* body = ink_program_body(program);
  CHECK(
    body->search_method == INK_SEARCH_LITERAL && !body->fast_compile && program->full_compile_ops == NULL &&
      program->tail_size == 0,
    "/%s/: a fast compile with no full compile to come",
    c->source
  );
  CHECK(nk_program_stateless(program), "/%s/: stateless from the start", c->source);
  nk_program_t before;
  memcpy(&before, program, sizeof(before));
  CHECK_EQ(literal_wrong(program, settings, cache, c), 0, "/%s/: the wrong matches", c->source);
  const ink_program_body_t* upgraded_body = NULL;
  CHECK(
    ink_program_upgrade(program, cache, &upgraded_body) == NK_SUCCESS && upgraded_body == body,
    "/%s/: no upgrade",
    c->source
  );
  CHECK(nk_program_linear_time(program), "/%s/: linear", c->source);
  nk_program_release_fast_compile(program);
  CHECK(nk_program_complete(program), "/%s/: complete", c->source);
  CHECK(memcmp(&before, program, sizeof(before)) == 0 && program->accumulated_ticks == 0, "/%s/: unchanged", c->source);
  nk_program_free(program);
}

// The fast compile of a literal is the last program, stateless from the start.
static void test_stateless_literals(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const literal_case_t cases[] = {
    {"[a-c]", 5, &nk_encoding_utf_8, "xbxc", 4, {1, 2}, {3, 4}, 3, 4, 2, 0},
    {"[a-c]+", 6, &nk_encoding_utf_8, "xabxc", 5, {1, 3}, {4, 5}, 1, 3, 2, 0},
    {"\\d+", 3, &nk_encoding_utf_8, "a12b3", 5, {1, 3}, {4, 5}, 1, 3, 2, 0},
    {"(?i)[a-c]+", 10, &nk_encoding_utf_8, "xAbxC", 5, {1, 3}, {4, 5}, 1, 3, 2, 0},
    {"[\\\\x]+", 6, &nk_encoding_shift_jis, "\x83\x5C\\x\x83\x5C", 6, {2, 4}, {3, 4}, 2, 4, 1, 0},
    {"\\d+",
     3,
     &nk_encoding_euc_jp,
     "1\xA4\xA2"
     "23",
     5,
     {0, 1},
     {4, 5},
     3,
     5,
     2,
     0},
  };
  const literal_case_t strings[] = {
    {"a", 1, &nk_encoding_utf_8, "xaxa", 4, {1, 2}, {3, 4}, 3, 4, 2, 0},
    {"abc", 3, &nk_encoding_utf_8, "xabcxabc", 8, {1, 4}, {5, 8}, 5, 8, 2, 3},
    // `©` is 0xC2 0xA9, whose second byte is that of `é`.
    {"\xC3\xA9", 2, &nk_encoding_utf_8, "\xC2\xA9\xC3\xA9x\xC3\xA9", 7, {2, 4}, {5, 7}, 5, 7, 2, 3},
    {"\xE3\x83\x86\xE3\x82\xAD\xE3\x82\xB9\xE3\x83\x88",
     12,
     &nk_encoding_utf_8,
     "\xE3\x83\x86\xE3\x82\xAD\xE3\x82\xB9\xE3\x83\x86\xE3\x82\xAD\xE3\x82\xB9\xE3\x83\x88",
     21,
     {9, 21},
     {9, 21},
     9,
     21,
     1,
     20},
    {"(?i)123", 7, &nk_encoding_utf_8, "12123x123", 9, {2, 5}, {6, 9}, 6, 9, 2, 4},
    {"(?i)\xE3\x83\x86\xE3\x82\xAD\xE3\x82\xB9\xE3\x83\x88",
     16,
     &nk_encoding_utf_8,
     "x\xE3\x83\x86\xE3\x82\xAD\xE3\x82\xB9\xE3\x83\x88",
     13,
     {1, 13},
     {1, 13},
     1,
     13,
     1,
     12},
    // `ソ` is 0x83 0x5C in Shift_JIS, whose second byte is that of `\`.
    {"\\\\", 2, &nk_encoding_shift_jis, "\x83\x5C\\x\\", 5, {2, 3}, {4, 5}, 2, 3, 2, 0},
    // `テキスト` in Shift_JIS, after 0x81 0x83, whose second byte begins it.
    {"\x83\x65\x83\x4C\x83\x58\x83\x67",
     8,
     &nk_encoding_shift_jis,
     "\x81\x83\x65\x83\x4C\x83\x58\x83\x67\x83\x65\x83\x4C\x83\x58\x83\x67",
     17,
     {9, 17},
     {9, 17},
     9,
     17,
     1,
     16},
    // `テスト` in EUC-JP, after 0xA4 0xA5, whose second byte begins it.
    {"\xA5\xC6\xA5\xB9\xA5\xC8",
     6,
     &nk_encoding_euc_jp,
     "\xA4\xA5\xC6\xA5\xB9\xA5\xC8\xA4\xA5\xC6\xA5\xB9\xA5\xC8",
     14,
     {8, 14},
     {8, 14},
     8,
     14,
     1,
     13},
    // `abc` in UTF-16LE, after U+6100 U+6200 U+6300, whose second bytes begin it.
    {"\x61\x00\x62\x00\x63\x00",
     6,
     &nk_encoding_utf_16le,
     "\x00\x61\x00\x62\x00\x63\x00\x00\x61\x00\x62\x00\x63\x00",
     14,
     {8, 14},
     {8, 14},
     8,
     14,
     1,
     12},
  };
  nk_match_options_t options = nk_match_options_default();
  options.upgrade_len = 3;
  options.upgrade_ticks = 1;
  nk_match_settings_t settings = {.match_options = &options};
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_stateless_literal(&cases[i], false, &settings, cache);
  }
  for (size_t i = 0; i < sizeof(strings) / sizeof(strings[0]); i++) {
    check_stateless_literal(&strings[i], true, &settings, cache);
  }
  // A row of the prefilter of the full compile holds 128 bytes.
  char long_source[130];
  memset(long_source, 'a', sizeof(long_source));
  for (size_t len = 128; len <= 129; len++) {
    nk_program_t* full = compile_in(long_source, len, &nk_encoding_utf_8, false, cache);
    nk_program_t* program = compile_in(long_source, len, &nk_encoding_utf_8, true, cache);
    if (full != NULL && program != NULL) {
      bool literal = ink_program_body(full)->search_method == INK_SEARCH_LITERAL;
      CHECK(literal == (len == 128), "`a` %zu times: the search of the full compile", len);
      CHECK(nk_program_stateless(program) == literal, "`a` %zu times: the fast compile", len);
    }
    nk_program_free(full);
    nk_program_free(program);
  }
  static const char* const upgrading[] = {"[a-c][ab]*", "a[bx]c", "(?i)abc", "(?i)\xC3\xA9"};
  for (size_t i = 0; i < sizeof(upgrading) / sizeof(upgrading[0]); i++) {
    nk_program_t* program = compile_in(upgrading[i], strlen(upgrading[i]), &nk_encoding_utf_8, true, cache);
    if (program != NULL) {
      CHECK(
        ink_program_body(program)->fast_compile && !nk_program_stateless(program),
        "/%s/: a fast compile to upgrade",
        upgrading[i]
      );
      nk_program_free(program);
    }
  }
  nk_encoding_cache_free(cache);
}

// A span of `NK_UNSET` if there is no match.
static nk_span_t backward_match(
  const nk_program_t* program,
  const nk_match_settings_t* settings,
  nk_encoding_cache_t* cache,
  const char* str,
  nk_span_t starts
) {
  nk_span_t captures[1] = {{NK_UNSET, NK_UNSET}};
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_error_t err =
    nk_match_backward(program, settings, cache, (const uint8_t*)str, strlen(str), starts, false, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "nk_match_backward");
  return matched ? captures[0] : (nk_span_t){NK_UNSET, NK_UNSET};
}

// A fast compile that only searches backward upgrades after the ticks past
// `upgrade_ticks`, which the positions that the prefilter passes over take as
// in a forward search, or on a string longer than `upgrade_len`.
static void test_backward_upgrades(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  // `t.e` fails from 2 and matches from 10, the only positions of `t`.
  const char* str = "xxtxxxxxxxtoexxxxxxx";
  nk_span_t whole = {0, strlen(str)};
  nk_span_t found = {10, 13};
  nk_span_t none = {NK_UNSET, NK_UNSET};
  typedef struct {
    bool by_len;
    nk_span_t starts;
    nk_span_t expected;
  } backward_case_t;
  const backward_case_t cases[] = {
    {false, whole, found},
    {false, {2, 2}, none},
    {true, whole, found},
    {true, {10, 10}, found},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const backward_case_t* c = &cases[i];
    nk_match_options_t options = nk_match_options_default();
    options.upgrade_len = c->by_len ? whole.end - 1 : SIZE_MAX;
    options.upgrade_ticks = c->by_len ? SIZE_MAX : 2;
    nk_match_settings_t settings = {.match_options = &options};
    nk_program_t* full = compile_in("t.e", 3, &nk_encoding_utf_8, false, cache);
    nk_program_t* program = compile_in("t.e", 3, &nk_encoding_utf_8, true, cache);
    if (full != NULL) {
      nk_span_t by_full = backward_match(full, &settings, cache, str, c->starts);
      CHECK(
        by_full.begin == c->expected.begin && by_full.end == c->expected.end,
        "the case %zu by the full compile",
        i
      );
    }
    if (program != NULL && CHECK(!upgraded(program), "the case %zu: a fast compile", i)) {
      size_t calls = 0;
      while (!upgraded(program) && calls < 10) {
        nk_span_t by_fast = backward_match(program, &settings, cache, str, c->starts);
        CHECK(
          by_fast.begin == c->expected.begin && by_fast.end == c->expected.end,
          "the case %zu: the call %zu",
          i,
          calls
        );
        calls++;
      }
      CHECK(upgraded(program), "the case %zu: upgraded after %zu calls", i, calls);
      CHECK(c->by_len == (calls == 1), "the case %zu: upgraded at the first call only by the length", i);
      nk_span_t after = backward_match(program, &settings, cache, str, c->starts);
      CHECK(after.begin == c->expected.begin && after.end == c->expected.end, "the case %zu after the upgrade", i);
    }
    nk_program_free(full);
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

void engine_api_register(test_add_fn_t add) {
  add("engine_api/pattern", test_pattern, NULL);
  add("engine_api/pattern_errors", test_pattern_errors, NULL);
  add("engine_api/program_errors", test_program_errors, NULL);
  add("engine_api/pattern_without_single_walk_program", test_pattern_without_single_walk_program, NULL);
  add("engine_api/single_walk_program", test_single_walk_program, NULL);
  add("engine_api/program_of_parse_result", test_program_of_parse_result, NULL);
  add("engine_api/may_have_program_errors", test_may_have_program_errors, NULL);
  add("engine_api/num_captures", test_num_captures, NULL);
  add("engine_api/host_settings", test_host_settings, NULL);
  add("engine_api/merged_limits", test_merged_limits, NULL);
  add("engine_api/successive_matches", test_successive_matches, NULL);
  add("engine_api/groups_unset_in_the_next_match", test_groups_unset_in_the_next_match, NULL);
  add("engine_api/match_at", test_match_at, NULL);
  add("engine_api/stacks_past_the_state", test_stacks_past_the_state, NULL);
  add("engine_api/no_encoding_cache", test_no_encoding_cache, NULL);
  add("engine_api/upgrade_by_ticks", test_upgrade_by_ticks, NULL);
  add("engine_api/upgrade_len", test_upgrade_len, NULL);
  add("engine_api/upgrade_ticks", test_upgrade_ticks, NULL);
  add("engine_api/upgrade_at_start", test_upgrade_at_start, NULL);
  add("engine_api/state_after_upgrade", test_state_after_upgrade, NULL);
  add("engine_api/matchings_upgrade", test_matchings_upgrade, NULL);
  add("engine_api/release_fast_compile", test_release_fast_compile, NULL);
  add("engine_api/match_exists", test_match_exists, NULL);
  add("engine_api/pattern_encodings", test_pattern_encodings, NULL);
  add("engine_api/matching_encodings", test_matching_encodings, NULL);
  add("engine_api/group_names", test_group_names, NULL);
  add("engine_api/match_backward", test_match_backward, NULL);
  add("engine_api/match_backward_by_table", test_match_backward_by_table, NULL);
  add("engine_api/match_in_span", test_match_in_span, NULL);
  add("engine_api/match_backward_in_span", test_match_backward_in_span, NULL);
  add("engine_api/starts", test_starts, NULL);
  add("engine_api/match_null", test_match_null, NULL);
  add("engine_api/iterator", test_iterator, NULL);
  add("engine_api/extra_when_needed", test_extra_when_needed, NULL);
  add("engine_api/groups_after_the_first_try", test_groups_after_the_first_try, NULL);
  add("engine_api/match_at_in_a_short_string", test_match_at_in_a_short_string, NULL);
  add("engine_api/virtual_machine_first_for_groups", test_virtual_machine_first_for_groups, NULL);
  add("engine_api/searches_from_alternating_contexts", test_searches_from_alternating_contexts, NULL);
  add("engine_api/ascii_sets_as_literals", test_ascii_sets_as_literals, NULL);
  add("engine_api/stateless_literals", test_stateless_literals, NULL);
  add("engine_api/backward_upgrades", test_backward_upgrades, NULL);
}
