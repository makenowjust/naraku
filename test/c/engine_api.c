#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/syntax.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_state.h>

#include <stdlib.h>
#include <string.h>

// The pattern of `source` in UTF-8, with its first program in `*out_program`.
static nk_pattern_t*
new_pattern(const char* source, nk_pattern_options_t options, nk_encoding_cache_t* cache, nk_program_t** out_program) {
  nk_pattern_t* pattern = NULL;
  const uint8_t* bytes = (const uint8_t*)source;
  nk_error_t err =
    nk_pattern_new(bytes, bytes + strlen(source), &nk_encoding_utf_8, options, cache, NULL, &pattern, out_program);
  CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source);
  return pattern;
}

static nk_program_t* new_program(const nk_pattern_t* pattern, const nk_encoding_t* enc, nk_encoding_cache_t* cache) {
  nk_program_t* program = NULL;
  CHECK_EQ(nk_program_new(pattern, enc, cache, NULL, &program), NK_SUCCESS, "nk_program_new");
  return program;
}

static nk_program_t* compile(const char* source, nk_pattern_options_t options, nk_encoding_cache_t* cache) {
  nk_program_t* program = NULL;
  nk_pattern_free(new_pattern(source, options, cache, &program));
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

// The errors that every encoding of a program has, which `nk_pattern_new`
// returns with no pattern, before those that the encoding may change.
static void test_pattern_errors(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const error_case_t cases[] = {
    {"ab)", NK_ERR_UNMATCHED_CLOSE_PARENTHESIS, 2, 1},
    {"(?=\\g<1>)(a\\K)", NK_ERR_KEEP_IN_LOOKAROUND, 3, 5},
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
      bytes + strlen(c->source),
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

// An error that the encoding of a program may change leaves the pattern with
// no first program, and `nk_program_new` of the encoding returns it.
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
    CHECK(program == NULL, "no first program");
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
    CHECK(program == NULL, "no first program of a complement of strings in UTF-8");
    size_t len = 0;
    const nk_parser_warning_t* warnings = nk_pattern_warnings(pattern, &len);
    CHECK(
      len == 1 && warnings[0].warning == NK_WARN_DUPLICATE_RANGE_IN_CHAR_CLASS && warnings[0].offset == 27,
      "the warning of a pattern with no first program"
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
    nk_pattern_new(source, source + 25, &nk_encoding_us_ascii, options, cache, NULL, &pattern, &program),
    NK_SUCCESS,
    "the pattern in US-ASCII"
  );
  CHECK(program != NULL && program->enc == &nk_encoding_us_ascii, "the first program in US-ASCII");
  nk_program_free(program);
  nk_pattern_free(pattern);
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
  program = compile("(**max_memo_table_size=100)(**max_dfa_cache_size=200)a", options, cache);
  if (program != NULL) {
    const nk_match_limits_t* limits = nk_program_match_limits(program);
    CHECK_EQ(limits->max_memo_table_size, 100, "the memo table lowered by the pattern");
    CHECK_EQ(limits->max_dfa_cache_size, 200, "the DFA cache lowered by the pattern");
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
    nk_error_t err = nk_search(program, state, cache, str, len, 0, &match, &matched);
    size_t found = 0;
    while (err == NK_SUCCESS && matched && found < MAX_MATCHES) {
      if (found < c->num_matches) {
        CHECK(memcmp(captures, c->ranges[found], n * sizeof(size_t)) == 0, "/%s/: the match %zu", c->source, found);
      }
      found++;
      err = nk_search_next(program, state, cache, str, len, &match, &match, &matched);
    }
    CHECK_EQ(err, NK_SUCCESS, "/%s/", c->source);
    CHECK_EQ(found, c->num_matches, "/%s/: the matches", c->source);
    nk_program_free(program);
  }
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

static void check_search(
  const nk_program_t* program,
  nk_matching_state_t* state,
  nk_encoding_cache_t* cache,
  const nk_match_t* previous,
  const size_t* expected,
  size_t n,
  const char* what
) {
  const uint8_t* str = (const uint8_t*)"abc def";
  size_t captures[8];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_error_t err = previous == NULL ? nk_search(program, state, cache, str, 7, 0, &match, &matched)
                                    : nk_search_next(program, state, cache, str, 7, previous, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "%s", what);
  CHECK(matched && memcmp(captures, expected, n * sizeof(size_t)) == 0, "%s", what);
}

static void test_programs_in_turn(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_program_t* groups = cache != NULL ? compile("(?>(\\w)(\\w)(\\w))", nk_pattern_options_default(), cache) : NULL;
  nk_program_t* word = cache != NULL ? compile("(?>\\w+)", nk_pattern_options_default(), cache) : NULL;
  if (groups != NULL && word != NULL && state != NULL) {
    size_t first_groups[8] = {0, 3, 0, 1, 1, 2, 2, 3};
    size_t next_groups[8] = {4, 7, 4, 5, 5, 6, 6, 7};
    size_t first_word[2] = {0, 3};
    size_t next_word[2] = {4, 7};
    nk_match_t previous_groups = {.captures = first_groups, .tried_at = 0};
    nk_match_t previous_word = {.captures = first_word, .tried_at = 0};
    check_search(word, state, cache, NULL, first_word, 2, "the first word");
    check_search(groups, state, cache, NULL, first_groups, 8, "the first match of the groups");
    check_search(word, state, cache, &previous_word, next_word, 2, "the next word");
    check_search(groups, state, cache, &previous_groups, next_groups, 8, "the next match of the groups");
    for (size_t i = 0; i < 4; i++) {
      nk_program_free(groups);
      groups = compile(i % 2 == 0 ? "(?>(\\w))" : "(?>(\\w)(\\w)(\\w))", nk_pattern_options_default(), cache);
      if (groups == NULL) {
        break;
      }
      size_t one_group[4] = {0, 1, 0, 1};
      check_search(
        groups,
        state,
        cache,
        NULL,
        i % 2 == 0 ? one_group : first_groups,
        i % 2 == 0 ? 4 : 8,
        "a program made again"
      );
    }
  }
  nk_program_free(groups);
  nk_program_free(word);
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
    CHECK_EQ(nk_match_at(program, state, cache, str, 3, 1, &match, &matched), NK_SUCCESS, "nk_match_at");
    CHECK(matched && captures[0] == 1 && captures[1] == 2 && match.tried_at == 1, "the match at 1");
    CHECK_EQ(nk_match_at(program, state, cache, str, 3, 0, &match, &matched), NK_SUCCESS, "nk_match_at");
    CHECK(!matched, "no match at 0");
    CHECK_EQ(nk_search(program, state, cache, str, 3, 0, &match, &matched), NK_SUCCESS, "nk_search");
    CHECK(!matched, "`\\G` at the start of the search");
  }
  nk_program_free(program);
  nk_matching_state_free(state);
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
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  if (program != NULL && state != NULL) {
    uint8_t str[80];
    memset(str, 'a', 40);
    for (size_t i = 40; i < 80; i += 2) {
      str[i] = 'a';
      str[i + 1] = 'b';
    }
    size_t captures[84];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    ink_matching_state_set_engine(state, INK_ENGINE_BACKTRACK);
    CHECK_EQ(nk_match_at(program, state, cache, str, 80, 0, &match, &matched), NK_SUCCESS, "nk_match_at");
    CHECK(matched && captures[0] == 0 && captures[1] == 80, "the match of the whole string");
    CHECK(matched && captures[2] == 0 && captures[3] == 1 && captures[82] == 78 && captures[83] == 79, "the groups");
    CHECK(state->choices != state->state_choices, "the choices grown out of the state");
    CHECK(state->trail != state->state_trail, "the trail grown out of the state");
    CHECK(state->regs != state->state_regs, "the registers grown out of the state");
    nk_matching_state_free(state);
    state = NULL;
    CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  }
  if (small != NULL && state != NULL) {
    nk_match_limits_t limits = nk_match_limits_default();
    limits.max_match_stack_size = 1;
    nk_matching_state_set_match_limits(state, &limits);
    const uint8_t str[] = "aa";
    size_t captures[4];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    CHECK_EQ(
      nk_match_at(small, state, cache, str, 2, 0, &match, &matched),
      NK_ERR_MATCH_STACK_LIMIT_EXCEEDED,
      "the stacks in a new state over the limit"
    );
  }
  nk_program_free(program);
  nk_program_free(small);
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

// The matching upgrades the program, whose full compile it makes with a cache
// of its own.
static void test_no_encoding_cache(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_program_t* program =
    cache != NULL ? compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache) : NULL;
  nk_encoding_cache_free(cache);
  if (program != NULL && state != NULL) {
    CHECK(ink_program_body(program)->fast_compile, "a fast compile");
    const uint8_t str[] = "ababababababababababababababababd";
    size_t len = sizeof(str) - 1;
    size_t captures[4];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    CHECK_EQ(nk_search(program, state, NULL, str, len, 0, &match, &matched), NK_SUCCESS, "nk_search");
    CHECK(matched && captures[0] == 0 && captures[1] == len, "the match of the whole string");
    CHECK(!ink_program_body(program)->fast_compile, "upgraded");
  }
  nk_program_free(program);
  nk_matching_state_free(state);
}

// `abc` has no memo place, and each search ticks at each position it fails
// from; the matching after the ticks past `upgrade_ticks` upgrades the program.
static void test_upgrade_by_ticks(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_program_t* program = cache != NULL ? compile("abc", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL && state != NULL) {
    CHECK(ink_program_body(program)->fast_compile, "a fast compile");
    const uint8_t str[] = "xxxxxxxxxxxxxxxxab";
    size_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = true;
    size_t calls = 0;
    while (ink_program_accumulated_ticks(program) <= NK_DEFAULT_UPGRADE_TICKS && calls <= NK_DEFAULT_UPGRADE_TICKS) {
      CHECK(ink_program_body(program)->fast_compile, "the call %zu by the fast compile", calls);
      CHECK_EQ(nk_search(program, state, cache, str, sizeof(str) - 1, 0, &match, &matched), NK_SUCCESS, "nk_search");
      CHECK(!matched, "no match");
      calls++;
    }
    CHECK(calls >= 2, "more calls than one by the fast compile");
    CHECK(ink_program_body(program)->fast_compile, "not yet upgraded");
    CHECK_EQ(nk_search(program, state, cache, str, sizeof(str) - 1, 0, &match, &matched), NK_SUCCESS, "nk_search");
    CHECK(!ink_program_body(program)->fast_compile, "upgraded after %zu calls", calls);
  }
  nk_program_free(program);
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

// A state that matched by the body of the fast compile runs the body of the
// full compile after another state has upgraded the program, and keeps
// nothing made for the body of the fast compile.
static void test_state_after_upgrade(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* first = NULL;
  nk_matching_state_t* second = NULL;
  CHECK_EQ(nk_matching_state_new(&first), NK_SUCCESS, "nk_matching_state_new");
  CHECK_EQ(nk_matching_state_new(&second), NK_SUCCESS, "nk_matching_state_new");
  nk_program_t* program =
    cache != NULL ? compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL && first != NULL && second != NULL) {
    const ink_program_body_t* fast = ink_program_body(program);
    CHECK(fast->fast_compile, "a fast compile");
    size_t captures[4];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    const uint8_t short_str[] = "abc";
    CHECK_EQ(nk_search(program, first, cache, short_str, 3, 0, &match, &matched), NK_SUCCESS, "the first search");
    CHECK(matched && captures[0] == 0 && captures[1] == 3, "the match of the first search");
    CHECK(first->vm_prog == fast, "the first state by the body of the fast compile");
    const uint8_t long_str[] = "ababababababababababababababababd";
    size_t len = sizeof(long_str) - 1;
    CHECK_EQ(nk_search(program, second, cache, long_str, len, 0, &match, &matched), NK_SUCCESS, "the upgrade");
    CHECK(matched && captures[0] == 0 && captures[1] == len, "the match of the upgrade");
    const ink_program_body_t* full = ink_program_body(program);
    CHECK(full != fast && !full->fast_compile, "the body of the full compile");
    CHECK(program->fast_compile_body == fast, "the body of the fast compile kept");
    CHECK(first->vm_prog == fast, "the first state not yet used again");
    CHECK_EQ(nk_search(program, first, cache, long_str, len, 0, &match, &matched), NK_SUCCESS, "the first state again");
    CHECK(matched && captures[0] == 0 && captures[1] == len, "the match of the first state again");
    CHECK(first->vm_prog == full, "the first state by the body of the full compile");
    CHECK(first->memo.prog == NULL || first->memo.prog == full, "the memo table of the first state");
    CHECK(first->absences.prog == NULL || first->absences.prog == full, "the absences of the first state");
    ink_matching_state_set_engine(first, INK_ENGINE_PIKE);
    CHECK_EQ(nk_search(program, first, cache, long_str, len, 0, &match, &matched), NK_SUCCESS, "by the Pike VM");
    CHECK(
      (first->ready & INK_STATE_READY_PIKE) == 0 || first->pike.classes_prog == NULL ||
        first->pike.classes_prog == full,
      "the classes of the Pike VM"
    );
    ink_matching_state_set_engine(first, INK_ENGINE_DFA);
    CHECK_EQ(nk_search(program, first, cache, long_str, len, 0, &match, &matched), NK_SUCCESS, "by the DFA");
    for (size_t i = 0; i < 2; i++) {
      CHECK(
        (first->ready & INK_STATE_READY_DFAS) == 0 || first->dfas[i].prog == NULL || first->dfas[i].prog == full,
        "the DFA %zu",
        i
      );
    }
  }
  nk_program_free(program);
  nk_matching_state_free(first);
  nk_matching_state_free(second);
  nk_encoding_cache_free(cache);
}

// Searches `str` for `abc` by `program`, and returns whether the search has
// upgraded it.
static bool
search_upgrades(nk_program_t* program, nk_matching_state_t* state, nk_encoding_cache_t* cache, const char* str) {
  size_t captures[2];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched;
  size_t len = strlen(str);
  CHECK_EQ(
    nk_search(program, state, cache, (const uint8_t*)str, len, 0, &match, &matched),
    NK_SUCCESS,
    "nk_search %s",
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
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = 5;
  nk_program_t* program = cache != NULL ? compile("abc", options, cache) : NULL;
  if (program != NULL && state != NULL) {
    CHECK(!search_upgrades(program, state, cache, "xxabc"), "no upgrade at the length 5");
    CHECK(search_upgrades(program, state, cache, "xxxabc"), "an upgrade at the length 6");
  }
  nk_program_free(program);
  program = cache != NULL ? compile("abc", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL && state != NULL) {
    nk_match_options_t by_matching = nk_match_options_default();
    by_matching.upgrade_len = 3;
    nk_matching_state_set_match_options(state, &by_matching);
    CHECK(!search_upgrades(program, state, cache, "abc"), "no upgrade at the length 3 of the matching");
    CHECK(search_upgrades(program, state, cache, "xabc"), "an upgrade at the length 4 of the matching");
    nk_matching_state_set_match_options(state, NULL);
  }
  nk_program_free(program);
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

// 0 for `upgrade_len` or `upgrade_ticks` at the head of the pattern or in
// the options of the compilation compiles the full compile from the start,
// and 0 in the options of a matching upgrades the program at its start. A
// setting at the head of the pattern replaces that option alone.
static void test_upgrade_at_start(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  static const char* const sources[] = {"(**upgrade_len=0)abc", "(**upgrade_ticks=0)abc"};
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
    nk_program_t* program = cache != NULL ? compile("abc", options, cache) : NULL;
    if (program != NULL) {
      CHECK(!ink_program_body(program)->fast_compile, "the full compile by the option %zu", i);
    }
    nk_program_free(program);
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_ticks = 9;
  nk_program_t* program = cache != NULL ? compile("(**upgrade_len=7)abc", options, cache) : NULL;
  if (program != NULL) {
    CHECK(ink_program_body(program)->fast_compile, "a fast compile with the setting 7");
    CHECK_EQ(nk_program_match_options(program)->upgrade_len, 7, "upgrade_len of the setting");
    CHECK_EQ(nk_program_match_options(program)->upgrade_ticks, 9, "upgrade_ticks of the options");
  }
  nk_program_free(program);
  for (size_t i = 0; i < 2 && state != NULL; i++) {
    program = cache != NULL ? compile("abc", nk_pattern_options_default(), cache) : NULL;
    if (program != NULL) {
      nk_match_options_t by_matching = nk_match_options_default();
      *(i == 0 ? &by_matching.upgrade_len : &by_matching.upgrade_ticks) = 0;
      nk_matching_state_set_match_options(state, &by_matching);
      CHECK(search_upgrades(program, state, cache, "abc"), "an upgrade by the option %zu of the first matching", i);
      nk_matching_state_set_match_options(state, NULL);
    }
    nk_program_free(program);
  }
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

// `upgrade_ticks` of the program, or of a matching, upgrades the program after
// the matchings have taken more ticks: the first search of `abc` takes some.
static void test_upgrade_ticks(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_ticks = 1;
  nk_program_t* program = cache != NULL ? compile("abc", options, cache) : NULL;
  if (program != NULL && state != NULL) {
    CHECK(!search_upgrades(program, state, cache, "xxxxab"), "no upgrade by the first search");
    CHECK(search_upgrades(program, state, cache, "xxxxab"), "an upgrade by the second search");
  }
  nk_program_free(program);
  program = cache != NULL ? compile("abc", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL && state != NULL) {
    CHECK(!search_upgrades(program, state, cache, "xxxxab"), "no upgrade by the first search");
    CHECK(!search_upgrades(program, state, cache, "xxxxab"), "no upgrade by the default upgrade_ticks");
    nk_match_options_t by_matching = nk_match_options_default();
    by_matching.upgrade_ticks = 1;
    nk_matching_state_set_match_options(state, &by_matching);
    CHECK(search_upgrades(program, state, cache, "xxxxab"), "an upgrade by upgrade_ticks of the matching");
    nk_matching_state_set_match_options(state, NULL);
  }
  nk_program_free(program);
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

static const char* const blowing_up = "ababababababababababababababababd";

typedef enum { BY_SEARCH, BY_MATCH_AT, BY_SEARCH_BACKWARD } matching_kind_t;

static const char* const matching_kind_names[] = {"nk_search", "nk_match_at", "nk_search_backward"};

// The end of the match of `str` by `program` from `pos`, `NK_UNSET` if none.
static size_t match_end(
  nk_program_t* program,
  nk_matching_state_t* state,
  nk_encoding_cache_t* cache,
  matching_kind_t kind,
  const char* str,
  size_t pos
) {
  size_t captures[4];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  const uint8_t* s = (const uint8_t*)str;
  size_t len = strlen(str);
  nk_error_t err;
  switch (kind) {
    case BY_SEARCH:
      err = nk_search(program, state, cache, s, len, pos, &match, &matched);
      break;
    case BY_MATCH_AT:
      err = nk_match_at(program, state, cache, s, len, pos, &match, &matched);
      break;
    default:
      err = nk_search_backward(program, state, cache, s, len, pos, &match, &matched);
      break;
  }
  CHECK_EQ(err, NK_SUCCESS, "%s on %s", matching_kind_names[kind], str);
  return err == NK_SUCCESS && matched ? captures[1] : NK_UNSET;
}

// A matching that upgrades the program at its start by `upgrade_len`, or on
// the way by the visits of the memo places, says so until the next matching by
// the state; a matching by the fast compile, or by another state after the
// upgrade, does not.
static void test_matching_state_upgraded(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  nk_matching_state_t* other = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  CHECK_EQ(nk_matching_state_new(&other), NK_SUCCESS, "nk_matching_state_new");
  if (cache != NULL && state != NULL && other != NULL) {
    CHECK(!nk_matching_state_upgraded(state), "no matching yet");
    nk_pattern_options_t at_start = nk_pattern_options_default();
    at_start.match_options.upgrade_len = 3;
    size_t len = strlen(blowing_up);
    for (matching_kind_t kind = BY_SEARCH; kind <= BY_SEARCH_BACKWARD; kind++) {
      const char* name = matching_kind_names[kind];
      bool backward = kind == BY_SEARCH_BACKWARD;
      nk_program_t* program = compile("abc", at_start, cache);
      if (program != NULL) {
        CHECK_EQ(match_end(program, state, cache, kind, "abc", backward ? 3 : 0), 3, "%s on abc", name);
        CHECK(!nk_matching_state_upgraded(state), "%s by the fast compile", name);
        CHECK_EQ(match_end(program, state, cache, kind, "xabc", backward ? 4 : 1), 4, "%s on xabc", name);
        CHECK(nk_matching_state_upgraded(state), "%s upgraded at the start", name);
        CHECK_EQ(match_end(program, state, cache, kind, "xabc", backward ? 4 : 1), 4, "%s again", name);
        CHECK(!nk_matching_state_upgraded(state), "%s after the upgrade", name);
      }
      nk_program_free(program);
      program = compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache);
      if (program != NULL) {
        CHECK_EQ(match_end(program, state, cache, kind, "abc", backward ? 3 : 0), 3, "%s on abc", name);
        CHECK(!nk_matching_state_upgraded(state), "%s by the fast compile", name);
        CHECK_EQ(match_end(program, state, cache, kind, blowing_up, backward ? len : 0), len, "%s blowing up", name);
        CHECK(nk_matching_state_upgraded(state), "%s upgraded on the way", name);
        CHECK_EQ(match_end(program, other, cache, kind, blowing_up, backward ? len : 0), len, "%s by the other", name);
        CHECK(!nk_matching_state_upgraded(other), "%s by the other state after the upgrade", name);
        CHECK(nk_matching_state_upgraded(state), "%s upgraded until the next matching by the state", name);
      }
      nk_program_free(program);
    }
  }
  nk_matching_state_free(state);
  nk_matching_state_free(other);
  nk_encoding_cache_free(cache);
}

// Searches `str` by `program`, and checks the whole match and the group.
static void check_whole_match(
  nk_program_t* program,
  nk_matching_state_t* state,
  nk_encoding_cache_t* cache,
  const char* str,
  size_t group_start,
  size_t group_end,
  const char* what
) {
  size_t captures[4];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  size_t len = strlen(str);
  CHECK_EQ(nk_search(program, state, cache, (const uint8_t*)str, len, 0, &match, &matched), NK_SUCCESS, "%s", what);
  CHECK(
    matched && captures[0] == 0 && captures[1] == len && captures[2] == group_start && captures[3] == group_end,
    "the match of %s",
    what
  );
}

// Releasing the body of the fast compile does nothing before the upgrade or
// after it was released, and leaves the matchings as they were.
static void test_release_fast_compile(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_program_t* program =
    cache != NULL ? compile("\\A(?:(a|ab|b)*c|(?:ab)*d)", nk_pattern_options_default(), cache) : NULL;
  if (program != NULL && state != NULL) {
    nk_program_release_fast_compile(program);
    CHECK(ink_program_body(program)->fast_compile, "the fast compile after the release before the upgrade");
    check_whole_match(program, state, cache, "abc", 1, 2, "abc before the upgrade");
    check_whole_match(program, state, cache, blowing_up, NK_UNSET, NK_UNSET, "the upgrade");
    CHECK(nk_matching_state_upgraded(state), "upgraded");
    CHECK(program->fast_compile_body != NULL, "the body of the fast compile kept");
    size_t size = nk_program_size(program);
    nk_program_release_fast_compile(program);
    CHECK(program->fast_compile_body == NULL, "the body of the fast compile released");
    CHECK(nk_program_size(program) < size, "the size without the body of the fast compile");
    check_whole_match(program, state, cache, "abc", 1, 2, "abc after the release");
    check_whole_match(program, state, cache, blowing_up, NK_UNSET, NK_UNSET, "the long string after the release");
    nk_program_release_fast_compile(program);
    CHECK(!ink_program_body(program)->fast_compile, "the full compile after the second release");
    check_whole_match(program, state, cache, "abc", 1, 2, "abc after the second release");
  }
  nk_program_free(program);
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  size_t start;
  bool matches;
} exists_case_t;

static void test_search_exists(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  if (!CHECK(cache != NULL && state != NULL, "the encoding cache and the state")) {
    nk_encoding_cache_free(cache);
    nk_matching_state_free(state);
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
    size_t captures[6];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
      ink_matching_state_set_engine(state, engines[e]);
      for (int again = 0; again < 2; again++) {
        bool matched = !c->matches;
        CHECK_EQ(nk_search(program, state, cache, str, len, c->start, &match, &matched), NK_SUCCESS, "/%s/", c->source);
        CHECK_EQ(
          matched,
          c->matches,
          "nk_search of /%s/ in %zu bytes from %zu (engine %zu)",
          c->source,
          len,
          c->start,
          e
        );
        matched = !c->matches;
        CHECK_EQ(nk_search_exists(program, state, cache, str, len, c->start, &matched), NK_SUCCESS, "/%s/", c->source);
        CHECK_EQ(
          matched,
          c->matches,
          "nk_search_exists of /%s/ in %zu bytes from %zu (engine %zu)",
          c->source,
          len,
          c->start,
          e
        );
      }
    }
    ink_matching_state_set_engine(state, INK_ENGINE_AUTO);
    nk_program_free(program);
  }
  nk_matching_state_free(state);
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
    nk_error_t err = nk_pattern_new(bytes, bytes + c->source_len, c->enc, options, cache, NULL, &pattern, &program);
    CHECK_EQ(err, c->error, "the error of the case %zu", i);
    nk_parse_light_result_t lights[] = {
      nk_parse_light(
        bytes,
        bytes + c->source_len,
        c->enc,
        options.parser_options,
        c->fixed_encoding,
        c->no_encoding,
        NULL
      ),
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
      bytes + cases[i].source_len,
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
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const char* source = "(?<b>x)?(?<a>.)(?<b>y)?";
  if (cache != NULL && state != NULL) {
    const uint8_t* bytes = (const uint8_t*)source;
    nk_pattern_new(
      bytes,
      bytes + strlen(source),
      &nk_encoding_utf_8,
      nk_pattern_options_default(),
      cache,
      NULL,
      &pattern,
      &program
    );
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
    CHECK_EQ(nk_pattern_group_number(pattern, b, b + 1, NULL), 3, "the last group of b");
    CHECK_EQ(nk_pattern_group_number(pattern, a, a + 1, NULL), 2, "the group of a");
    CHECK_EQ(nk_pattern_group_number(pattern, c, c + 1, NULL), 0, "no group of c");
    CHECK_EQ(nk_pattern_group_number(pattern, b, b, NULL), 0, "no group of the empty name");
    const struct {
      const char* str;
      uint32_t num;
    } matches[] = {{"xa", 1}, {"ay", 3}, {"xay", 3}, {"a", 3}};
    for (size_t i = 0; i < sizeof(matches) / sizeof(matches[0]); i++) {
      size_t captures[8];
      nk_match_t match = {.captures = captures, .tried_at = 0};
      bool matched = false;
      const uint8_t* str = (const uint8_t*)matches[i].str;
      CHECK_EQ(
        nk_search(program, state, cache, str, strlen(matches[i].str), 0, &match, &matched),
        NK_SUCCESS,
        "nk_search"
      );
      if (CHECK(matched, "a match of %s", matches[i].str)) {
        CHECK_EQ(nk_pattern_group_number(pattern, b, b + 1, &match), matches[i].num, "b in %s", matches[i].str);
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
  nk_matching_state_free(state);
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

static void check_backward(
  const backward_case_t* c,
  const char* str,
  size_t len,
  nk_matching_state_t* state,
  nk_encoding_cache_t* cache
) {
  const uint8_t* bytes = (const uint8_t*)c->source;
  nk_pattern_options_t options = nk_pattern_options_default();
  options.fixed_encoding = true;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  nk_error_t err = nk_pattern_new(bytes, bytes + strlen(c->source), c->enc, options, cache, NULL, &pattern, &program);
  nk_pattern_free(pattern);
  if (!CHECK_EQ(err, NK_SUCCESS, "the pattern /%s/", c->source)) {
    return;
  }
  size_t captures[4];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = true;
  err = nk_search_backward(program, state, cache, (const uint8_t*)str, len, c->start, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "/%s/ from %zu", c->source, c->start);
  if (c->begin == NO_MATCH) {
    CHECK(!matched, "/%s/ from %zu: no match", c->source, c->start);
  } else {
    CHECK(
      matched && captures[0] == c->begin && captures[1] == c->end,
      "/%s/ from %zu: (%zu, %zu)",
      c->source,
      c->start,
      c->begin,
      c->end
    );
  }
  nk_program_free(program);
}

static void test_search_backward(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  if (!CHECK(cache != NULL && state != NULL, "the encoding cache and the state")) {
    nk_encoding_cache_free(cache);
    nk_matching_state_free(state);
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
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_backward(&cases[i], cases[i].str, cases[i].len, state, cache);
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
      check_backward(&long_cases[i], sjis, len, state, cache);
    }
    free(sjis);
  }
  nk_matching_state_free(state);
  nk_encoding_cache_free(cache);
}

void engine_api_register(test_add_fn_t add) {
  add("engine_api/pattern", test_pattern, NULL);
  add("engine_api/pattern_errors", test_pattern_errors, NULL);
  add("engine_api/program_errors", test_program_errors, NULL);
  add("engine_api/num_captures", test_num_captures, NULL);
  add("engine_api/host_settings", test_host_settings, NULL);
  add("engine_api/merged_limits", test_merged_limits, NULL);
  add("engine_api/successive_matches", test_successive_matches, NULL);
  add("engine_api/programs_in_turn", test_programs_in_turn, NULL);
  add("engine_api/match_at", test_match_at, NULL);
  add("engine_api/stacks_past_the_state", test_stacks_past_the_state, NULL);
  add("engine_api/no_encoding_cache", test_no_encoding_cache, NULL);
  add("engine_api/upgrade_by_ticks", test_upgrade_by_ticks, NULL);
  add("engine_api/upgrade_len", test_upgrade_len, NULL);
  add("engine_api/upgrade_ticks", test_upgrade_ticks, NULL);
  add("engine_api/upgrade_at_start", test_upgrade_at_start, NULL);
  add("engine_api/state_after_upgrade", test_state_after_upgrade, NULL);
  add("engine_api/matching_state_upgraded", test_matching_state_upgraded, NULL);
  add("engine_api/release_fast_compile", test_release_fast_compile, NULL);
  add("engine_api/search_exists", test_search_exists, NULL);
  add("engine_api/pattern_encodings", test_pattern_encodings, NULL);
  add("engine_api/matching_encodings", test_matching_encodings, NULL);
  add("engine_api/group_names", test_group_names, NULL);
  add("engine_api/search_backward", test_search_backward, NULL);
}
