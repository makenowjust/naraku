#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/internal/engine.h>

#include <string.h>

static nk_pattern_t* new_pattern(const char* source, nk_pattern_options_t options) {
  nk_pattern_t* pattern = NULL;
  nk_parser_error_t error;
  const uint8_t* bytes = (const uint8_t*)source;
  nk_error_t err = nk_pattern_new(bytes, bytes + strlen(source), &nk_encoding_utf_8, options, &error, &pattern);
  CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source);
  return pattern;
}

static nk_program_t* new_program(const nk_pattern_t* pattern, const nk_encoding_t* enc, nk_encoding_cache_t* cache) {
  nk_program_t* program = NULL;
  CHECK_EQ(nk_program_new(pattern, enc, cache, NULL, &program), NK_SUCCESS, "nk_program_new");
  return program;
}

static nk_program_t* compile(const char* source, nk_pattern_options_t options, nk_encoding_cache_t* cache) {
  nk_pattern_t* pattern = new_pattern(source, options);
  if (pattern == NULL) {
    return NULL;
  }
  nk_program_t* program = new_program(pattern, &nk_encoding_utf_8, cache);
  nk_pattern_free(pattern);
  return program;
}

static void test_pattern(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  nk_pattern_t* pattern = new_pattern("(*timeout=2)(a)]", nk_pattern_options_default());
  if (pattern != NULL) {
    size_t len = 0;
    const nk_parser_warning_t* warnings = nk_pattern_warnings(pattern, &len);
    CHECK_EQ(len, 1, "the warnings");
    CHECK(
      len == 1 && warnings[0].warning == NK_WARN_LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS && warnings[0].offset == 15,
      "the place of the warning"
    );
    const nk_execution_settings_t* settings = nk_pattern_execution_settings(pattern);
    CHECK_EQ(settings->written, NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS, "the settings written");
    CHECK_EQ(settings->match_limits.match_timeout_ns, UINT64_C(2000000000), "the timeout written");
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
  nk_encoding_cache_free(cache);
}

static void test_errors(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const uint8_t source[] = "ab)";
  nk_pattern_t* pattern = NULL;
  nk_parser_error_t error = {.error = NK_SUCCESS};
  nk_error_t err =
    nk_pattern_new(source, source + 3, &nk_encoding_utf_8, nk_pattern_options_default(), &error, &pattern);
  CHECK_EQ(err, NK_ERR_UNMATCHED_CLOSE_PARENTHESIS, "an error of parsing");
  CHECK(pattern == NULL, "no pattern");
  CHECK(error.error == err && error.offset == 2 && error.length == 1, "the place of the error of parsing");

  nk_pattern_options_t options = nk_pattern_options_default();
  options.must_be_memoizable = true;
  pattern = new_pattern("(a*)\\1", options);
  if (pattern != NULL) {
    nk_program_t* program = NULL;
    error = (nk_parser_error_t){.error = NK_SUCCESS};
    err = nk_program_new(pattern, &nk_encoding_utf_8, cache, &error, &program);
    CHECK_EQ(err, NK_ERR_NOT_MEMOIZABLE, "an error of compiling");
    CHECK(program == NULL, "no program");
    CHECK(error.error == err && error.offset == 0 && error.length == 6, "the place of the error of compiling");
    nk_pattern_free(pattern);
  }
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
  nk_pattern_t* pattern = new_pattern("(a*)\\1", options);
  if (pattern != NULL) {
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
      CHECK_EQ(ink_program_match_limits(program)->match_timeout_ns, timeouts[i].timeout_ns, "the timeout %zu", i);
      nk_program_free(program);
    }
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_limits.max_match_stack_size = 1000;
  options.match_options.memo_table = NK_MEMO_TABLE_STRATEGY_KEEP_ALL;
  nk_program_t* program = compile("(**max_match_stack_size=100)(**memo_table=evict)a", options, cache);
  if (program != NULL) {
    CHECK_EQ(ink_program_match_limits(program)->max_match_stack_size, 100, "the lower limit of the pattern");
    CHECK_EQ(ink_program_match_options(program)->memo_table, NK_MEMO_TABLE_STRATEGY_EVICT, "the strategy written");
    nk_program_free(program);
  }
  options.match_limits.max_match_stack_size = 50;
  program = compile("(**max_match_stack_size=100)a", options, cache);
  if (program != NULL) {
    CHECK_EQ(ink_program_match_limits(program)->max_match_stack_size, 50, "the lower limit of the host");
    CHECK_EQ(
      ink_program_match_options(program)->memo_table,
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

static void test_successive_matches(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  if (!CHECK(cache != NULL && state != NULL, "the encoding cache and the state")) {
    nk_encoding_cache_free(cache);
    nk_matching_state_free(state);
    return;
  }
  for (size_t i = 0; i < sizeof(MATCHES_CASES) / sizeof(MATCHES_CASES[0]); i++) {
    const matches_case_t* c = &MATCHES_CASES[i];
    nk_program_t* program = compile(c->source, nk_pattern_options_default(), cache);
    if (program == NULL) {
      continue;
    }
    size_t n = 2 * (nk_program_num_captures(program) + 1);
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    size_t captures[4];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    nk_error_t err = nk_search(program, state, str, len, 0, &match, &matched);
    size_t found = 0;
    while (err == NK_SUCCESS && matched && found < MAX_MATCHES) {
      if (found < c->num_matches) {
        CHECK(memcmp(captures, c->ranges[found], n * sizeof(size_t)) == 0, "/%s/: the match %zu", c->source, found);
      }
      found++;
      err = nk_search_next(program, state, str, len, &match, &match, &matched);
    }
    CHECK_EQ(err, NK_SUCCESS, "/%s/", c->source);
    CHECK_EQ(found, c->num_matches, "/%s/: the matches", c->source);
    nk_program_free(program);
  }
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

static void test_match_at(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_program_t* program = cache != NULL ? compile("\\Gb", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL && state != NULL) {
    const uint8_t str[] = "abb";
    size_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    CHECK_EQ(nk_match_at(program, state, str, 3, 1, &match, &matched), NK_SUCCESS, "nk_match_at");
    CHECK(matched && captures[0] == 1 && captures[1] == 2 && match.tried_at == 1, "the match at 1");
    CHECK_EQ(nk_match_at(program, state, str, 3, 0, &match, &matched), NK_SUCCESS, "nk_match_at");
    CHECK(!matched, "no match at 0");
    CHECK_EQ(nk_search(program, state, str, 3, 0, &match, &matched), NK_SUCCESS, "nk_search");
    CHECK(!matched, "`\\G` at the start of the search");
  }
  nk_program_free(program);
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

void engine_api_register(test_add_fn_t add) {
  add("engine_api/pattern", test_pattern, NULL);
  add("engine_api/errors", test_errors, NULL);
  add("engine_api/host_settings", test_host_settings, NULL);
  add("engine_api/merged_limits", test_merged_limits, NULL);
  add("engine_api/successive_matches", test_successive_matches, NULL);
  add("engine_api/match_at", test_match_at, NULL);
}
