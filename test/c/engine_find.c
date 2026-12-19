#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/state.h>

#include <string.h>

#define NO_MATCH SIZE_MAX
#define UNTOUCHED (SIZE_MAX - 1)
#define MAX_MATCHES 4
#define ENGINE_BIT(engine) (UINT32_C(1) << (engine))

static const ink_engine_t ENGINES[] = {INK_ENGINE_AUTO, INK_ENGINE_BACKTRACK, INK_ENGINE_PIKE, INK_ENGINE_DFA};

static nk_program_t* compile(const char* source, nk_encoding_cache_t* cache) {
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const uint8_t* bytes = (const uint8_t*)source;
  nk_pattern_options_t options = nk_pattern_options_default();
  nk_error_t err = nk_pattern_new(bytes, strlen(source), &nk_encoding_utf_8, options, cache, NULL, &pattern, &program);
  if (err == NK_SUCCESS && program == NULL) {
    err = nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &program);
  }
  nk_pattern_free(pattern);
  CHECK_EQ(err, NK_SUCCESS, "the program of /%s/", source);
  return program;
}

typedef enum { FIND, FIND_IN_SPAN, FIND_BACKWARD, FIND_BACKWARD_IN_SPAN } find_kind_t;

static const char* const FIND_NAMES[] = {"nk_find", "nk_find_in_span", "nk_find_backward", "nk_find_backward_in_span"};

typedef struct {
  const char* source;
  const char* str;
  size_t start;
  size_t last_start;
  size_t begin;
  size_t end;
  size_t tried_at;
} find_case_t;

static nk_error_t find_by(
  find_kind_t kind,
  nk_match_state_t* state,
  nk_encoding_cache_t* cache,
  const find_case_t* c,
  nk_match_t* match,
  bool* matched
) {
  const uint8_t* str = (const uint8_t*)c->str;
  size_t len = strlen(c->str);
  switch (kind) {
    case FIND:
      return nk_find(state, cache, str, len, c->start, match, matched);
    case FIND_IN_SPAN:
      return nk_find_in_span(state, cache, str, len, c->start, c->last_start, match, matched);
    case FIND_BACKWARD:
      return nk_find_backward(state, cache, str, len, c->start, match, matched);
    default:
      return nk_find_backward_in_span(state, cache, str, len, c->start, c->last_start, match, matched);
  }
}

static void check_find(find_kind_t kind, const find_case_t* c, bool complete, nk_encoding_cache_t* cache) {
  nk_program_t* program = compile(c->source, cache);
  if (program == NULL) {
    return;
  }
  if (complete) {
    nk_program_complete(program);
  }
  for (size_t e = 0; e < sizeof(ENGINES) / sizeof(ENGINES[0]); e++) {
    size_t captures[4] = {UNTOUCHED, UNTOUCHED, UNTOUCHED, UNTOUCHED};
    nk_match_t match = {.captures = captures, .tried_at = UNTOUCHED};
    bool matched = c->begin == NO_MATCH;
    nk_match_state_t state;
    nk_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, ENGINES[e]);
    nk_error_t err = find_by(kind, &state, cache, c, &match, &matched);
    nk_match_state_destroy(&state);
    CHECK_EQ(err, NK_SUCCESS, "%s of /%s/", FIND_NAMES[kind], c->source);
    if (c->begin == NO_MATCH) {
      CHECK(
        !matched,
        "%s of /%s/ in \"%s\" from %zu to %zu (engine %zu, complete %d): no match",
        FIND_NAMES[kind],
        c->source,
        c->str,
        c->start,
        c->last_start,
        e,
        complete
      );
    } else {
      CHECK(
        matched && captures[0] == c->begin && captures[1] == c->end && match.tried_at == c->tried_at,
        "%s of /%s/ in \"%s\" from %zu to %zu (engine %zu, complete %d): (%zu, %zu) tried at %zu, not (%zu, %zu) "
        "tried at %zu",
        FIND_NAMES[kind],
        c->source,
        c->str,
        c->start,
        c->last_start,
        e,
        complete,
        c->begin,
        c->end,
        c->tried_at,
        captures[0],
        captures[1],
        match.tried_at
      );
    }
    CHECK(
      captures[2] == UNTOUCHED && captures[3] == UNTOUCHED,
      "%s of /%s/ (engine %zu): only the whole match",
      FIND_NAMES[kind],
      c->source,
      e
    );
  }
  nk_program_free(program);
}

static void check_finds(find_kind_t kind, const find_case_t* cases, size_t n) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  for (size_t i = 0; i < n; i++) {
    check_find(kind, &cases[i], false, cache);
    check_find(kind, &cases[i], true, cache);
  }
  nk_encoding_cache_free(cache);
}

static void test_find(const void* arg) {
  (void)arg;
  const find_case_t cases[] = {
    {"ab+c", "xabbbc", 0, 0, 1, 6, 1},
    {"a(b+)c", "xabbcx", 0, 0, 1, 5, 1},
    {"a(b+)c", "xabbcx", 2, 0, NO_MATCH, NO_MATCH, NO_MATCH},
    {"(a|ab)(c|bcd)", "abcd", 0, 0, 0, 4, 0},
    {"(\\w+)@(\\w+)", "to: ab@cd.", 0, 0, 4, 9, 4},
    {"(?<y>\\d+)-(?<m>\\d+)", "on 2026-12.", 0, 0, 3, 10, 3},
    {"(x)*", "abc", 1, 0, 1, 1, 1},
    {"(b)$", "ab\nab", 0, 0, 1, 2, 1},
    {"(.*)b", "aa\nxb", 0, 0, 3, 5, 3},
    {"(\\w+)\\z", "aa bb cc dd ee ff gg hh ii jj kk ll mm nn", 0, 0, 39, 41, 39},
    {"([a-z]+)@b", "12 ab@b", 0, 0, 3, 7, 3},
    {"a\\Kb", "xab", 0, 0, 2, 3, 1},
    {"(a)\\K(b)", "xab", 0, 0, 2, 3, 1},
    {"(a+)\\Kb", "xaab", 0, 0, 3, 4, 1},
    {"\\Ga", "aab", 1, 0, 1, 2, 1},
    {"\\G(a)", "bab", 0, 0, NO_MATCH, NO_MATCH, NO_MATCH},
    {"(?<=x)(a)", "ya xa", 0, 0, 4, 5, 4},
    {"(?<!x)(a)", "xa a", 0, 0, 3, 4, 3},
    {"(a)(?=b)", "acab", 0, 0, 2, 3, 2},
    {"(\\w)\\1", "abccd", 0, 0, 2, 4, 2},
    {"(?<c>\\w)\\k<c>x", "aabbx", 0, 0, 2, 5, 2},
    {"(?~abc)", "xxabcx", 0, 0, 0, 4, 0},
    {"(a)", "a", 2, 0, NO_MATCH, NO_MATCH, NO_MATCH},
    {"abc", "xxabc", 0, 0, 2, 5, 2},
    {"\\X", "a\xCC\x81z", 0, 0, 0, 3, 0},
    {"(\xE3\x81\x82)", "\xE3\x81\x84\xE3\x81\x82", 0, 0, 3, 6, 3},
  };
  check_finds(FIND, cases, sizeof(cases) / sizeof(cases[0]));
}

static void test_find_in_span(const void* arg) {
  (void)arg;
  const find_case_t cases[] = {
    {"a(b+)c", "abxabbc", 0, 2, NO_MATCH, NO_MATCH, NO_MATCH},
    {"a(b+)c", "abxabbc", 0, 3, 3, 7, 3},
    {"a(b+)c", "xabbbbc", 1, 1, 1, 7, 1},
    {"(\\w)\\1x", "aabbx", 0, 1, NO_MATCH, NO_MATCH, NO_MATCH},
    {"(\\w)\\1x", "aabbx", 0, 2, 2, 5, 2},
    {"a\\Kb", "xab", 0, 0, NO_MATCH, NO_MATCH, NO_MATCH},
    {"a\\Kb", "xab", 0, 1, 2, 3, 1},
    {"(?<=x)(a)", "xa", 1, 1, 1, 2, 1},
    {"(a)$", "aa", 0, 0, NO_MATCH, NO_MATCH, NO_MATCH},
    {"(a)$", "aa", 0, 1, 1, 2, 1},
    {"\\G(a)", "aab", 1, 2, 1, 2, 1},
    {"(a)", "aa", 1, 0, NO_MATCH, NO_MATCH, NO_MATCH},
  };
  check_finds(FIND_IN_SPAN, cases, sizeof(cases) / sizeof(cases[0]));
}

static void test_find_backward(const void* arg) {
  (void)arg;
  const find_case_t cases[] = {
    {"a(b)", "abab", 4, 0, 2, 4, 2},
    {"a(b)", "abab", 1, 0, 0, 2, 0},
    {"(a|ab)(c|bcd)", "abcd", 4, 0, 0, 4, 0},
    {"a\\Kb", "ab", 2, 0, 1, 2, 0},
    {"(\\w)\\1", "aabb", 4, 0, 2, 4, 2},
    {"\\G(a)", "aab", 1, 0, 1, 2, 1},
    {"\\G(a)", "aab", 2, 0, NO_MATCH, NO_MATCH, NO_MATCH},
    {"(?<=x)(a)", "xaa", 2, 0, 1, 2, 1},
    {"(x)*", "abc", 3, 0, 3, 3, 3},
    {"(b)\\z", "bb\nb", 2, 0, NO_MATCH, NO_MATCH, NO_MATCH},
  };
  check_finds(FIND_BACKWARD, cases, sizeof(cases) / sizeof(cases[0]));
}

static void test_find_backward_in_span(const void* arg) {
  (void)arg;
  const find_case_t cases[] = {
    {"(a)", "abca", 4, 3, 3, 4, 3},
    {"(a)", "abca", 2, 1, NO_MATCH, NO_MATCH, NO_MATCH},
    {"(a)", "abca", 2, 0, 0, 1, 0},
    {"([ab]+)c", "acxxbbc", 7, 4, 5, 7, 5},
    {"([ab]+)c", "acxxbbc", 7, 6, NO_MATCH, NO_MATCH, NO_MATCH},
    {"a\\Kb", "xab", 3, 1, 2, 3, 1},
    {"a\\Kb", "xab", 3, 2, NO_MATCH, NO_MATCH, NO_MATCH},
    {"(a)(?=b)", "abab", 3, 1, 2, 3, 2},
    {"(a)", "aa", 0, 1, NO_MATCH, NO_MATCH, NO_MATCH},
  };
  check_finds(FIND_BACKWARD_IN_SPAN, cases, sizeof(cases) / sizeof(cases[0]));
}

typedef struct {
  const char* source;
  const char* str;
  size_t num_matches;
  size_t begin_end_tried_at[MAX_MATCHES][3];
} next_case_t;

static void check_next(const next_case_t* c, nk_encoding_cache_t* cache) {
  nk_program_t* program = compile(c->source, cache);
  if (program == NULL) {
    return;
  }
  const uint8_t* str = (const uint8_t*)c->str;
  size_t len = strlen(c->str);
  for (size_t e = 0; e < sizeof(ENGINES) / sizeof(ENGINES[0]); e++) {
    size_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    nk_match_state_t state;
    nk_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, ENGINES[e]);
    nk_error_t err = nk_find(&state, cache, str, len, 0, &match, &matched);
    size_t found = 0;
    while (err == NK_SUCCESS && matched && found < MAX_MATCHES) {
      if (found < c->num_matches) {
        const size_t* m = c->begin_end_tried_at[found];
        CHECK(
          captures[0] == m[0] && captures[1] == m[1] && match.tried_at == m[2],
          "/%s/ in \"%s\" (engine %zu): the match %zu (%zu, %zu) tried at %zu",
          c->source,
          c->str,
          e,
          found,
          captures[0],
          captures[1],
          match.tried_at
        );
      }
      found++;
      err = nk_find_next(&state, cache, str, len, &match, &match, &matched);
    }
    nk_match_state_destroy(&state);
    CHECK_EQ(err, NK_SUCCESS, "/%s/", c->source);
    CHECK_EQ(found, c->num_matches, "/%s/ in \"%s\" (engine %zu): the matches", c->source, c->str, e);
  }
  nk_program_free(program);
}

static void test_find_next(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const next_case_t cases[] = {
    {"(a)|", "bab", 4, {{0, 0, 0}, {1, 2, 1}, {2, 2, 2}, {3, 3, 3}}},
    {"(x)*", "\xE3\x81\x82\xE3\x81\x84", 3, {{0, 0, 0}, {3, 3, 3}, {6, 6, 6}}},
    {"a\\K", "aaa", 3, {{1, 1, 0}, {2, 2, 1}, {3, 3, 2}}},
    {"(a)?\\K", "aa", 2, {{1, 1, 0}, {2, 2, 1}}},
    {"\\G(a)", "aab", 2, {{0, 1, 0}, {1, 2, 1}}},
    {"(\\w+)", "ab cd", 2, {{0, 2, 0}, {3, 5, 3}}},
    {"(a|ab)(c|bcd)", "abcdabcd", 2, {{0, 4, 0}, {4, 8, 4}}},
    {"(\\w)\\1", "aabbcd", 2, {{0, 2, 0}, {2, 4, 2}}},
    {"(?<=a)(b)", "abbab", 2, {{1, 2, 1}, {4, 5, 4}}},
    {"(x)", "abc", 0, {{0}}},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_next(&cases[i], cache);
  }
  nk_encoding_cache_free(cache);
}

static void test_next_after_the_other(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_program_t* program = cache != NULL ? compile("(a)?\\K", cache) : NULL;
  if (program != NULL) {
    const uint8_t str[] = "aaa";
    size_t groups[4];
    nk_match_t full = {.captures = groups, .tried_at = 0};
    size_t whole[2];
    nk_match_t found = {.captures = whole, .tried_at = 0};
    bool matched;
    nk_match_state_t state;
    nk_match_state_init(&state, program, NULL);
    CHECK_EQ(nk_search(&state, cache, str, 3, 0, &full, &matched), NK_SUCCESS, "nk_search");
    CHECK(matched && groups[0] == 1 && groups[1] == 1 && full.tried_at == 0, "the first match");
    CHECK_EQ(nk_find_next(&state, cache, str, 3, &full, &found, &matched), NK_SUCCESS, "nk_find_next");
    CHECK(matched && whole[0] == 2 && whole[1] == 2 && found.tried_at == 1, "the second match");
    CHECK_EQ(nk_search_next(&state, cache, str, 3, &found, &full, &matched), NK_SUCCESS, "nk_search_next");
    CHECK(matched && groups[0] == 3 && groups[1] == 3 && groups[2] == 2 && full.tried_at == 2, "the third match");
    nk_match_state_destroy(&state);
  }
  nk_program_free(program);
  nk_encoding_cache_free(cache);
}

typedef struct {
  const char* source;
  const char* str;
  uint32_t search_engines;
  uint32_t find_engines;
} engines_case_t;

static void test_no_engine_after_the_dfa(const void* arg) {
  (void)arg;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return;
  }
  const uint32_t dfa = ENGINE_BIT(INK_ENGINE_DFA);
  const uint32_t vm = ENGINE_BIT(INK_ENGINE_BACKTRACK);
  const engines_case_t cases[] = {
    {"a(b+)c", "xxabbc", dfa | vm, dfa},
    {"(\\d+)-(\\d+)", "xx12-34", dfa | vm, dfa},
    {"a(b+)\\Kc", "xxabbc", dfa | vm, dfa | vm},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const engines_case_t* c = &cases[i];
    nk_program_t* program = compile(c->source, cache);
    if (program == NULL) {
      continue;
    }
    nk_program_complete(program);
    const uint8_t* str = (const uint8_t*)c->str;
    size_t len = strlen(c->str);
    size_t captures[6];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched;
    nk_match_state_t state;
    nk_match_state_init(&state, program, NULL);
    CHECK_EQ(nk_search(&state, cache, str, len, 0, &match, &matched), NK_SUCCESS, "nk_search of /%s/", c->source);
    CHECK_EQ(ink_match_state_engines_used(&state), c->search_engines, "the engines of nk_search of /%s/", c->source);
    CHECK_EQ(nk_find(&state, cache, str, len, 0, &match, &matched), NK_SUCCESS, "nk_find of /%s/", c->source);
    CHECK_EQ(ink_match_state_engines_used(&state), c->find_engines, "the engines of nk_find of /%s/", c->source);
    nk_match_state_destroy(&state);
    nk_program_free(program);
  }
  nk_encoding_cache_free(cache);
}

void engine_find_register(test_add_fn_t add) {
  add("engine_find/find", test_find, NULL);
  add("engine_find/find_in_span", test_find_in_span, NULL);
  add("engine_find/find_backward", test_find_backward, NULL);
  add("engine_find/find_backward_in_span", test_find_backward_in_span, NULL);
  add("engine_find/find_next", test_find_next, NULL);
  add("engine_find/next_after_the_other", test_next_after_the_other, NULL);
  add("engine_find/no_engine_after_the_dfa", test_no_engine_after_the_dfa, NULL);
}
