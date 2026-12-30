#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/state.h>

#include <stdlib.h>
#include <string.h>

#define MAX_CAPTURES 3

typedef struct {
  const char* pattern;
  const char* head;
  const char* unit;
  size_t times;
  const char* tail;
} series_case_t;

static const series_case_t CASES[] = {
  {"a*b|a", "", "a", 200, ""},
  {"a*b|a", "", "a", 100, "baaa"},
  {"a*b|a", "", "a", 4096, "caaabaaa"},
  {"(?:a|a)*?b|a", "", "a", 200, ""},
  {"(?:a|a)*(?=b)|a", "", "a", 200, ""},
  {"b[a-z]*!|b", "", "ba", 100, ""},
  {"(?:ab)*c|a", "", "ab", 100, ""},
  {"(?:aa)*b|a", "", "a", 201, ""},
  {"\\w+@|\\w", "hi@there ", "abcdefghij", 10, " x@y"},
  {"\\p{Word}+@|\\p{Word}", "", "\xE6\x97\xA5\xE6\x9C\xAC\xE8\xAA\x9E", 60, " \xE3\x81\x82@"},
  {"(a*b|a)", "", "a", 200, ""},
  {"(\\w+)@|(\\w)", "", "abcdefghijklmnopqrstuvwxyz", 4, " x@y"},
  {"a+$|a", "", "a", 200, "b"},
  {"a+$|a", "", "a", 200, "\naaa"},
  {"\\w*\\b!|\\w", "", "abcdefghij", 20, " !x"},
  {"\\b\\w+b|\\w", "", "aaaaaaaaaa", 20, " c"},
  {"a*(?!b)|a", "", "a", 200, "b"},
  {"\\w+", "", "words and more words ", 20, ""},
  {"a{0,3}b|a", "", "aaab", 50, "a"},
  {"x*", "", "abc", 50, ""},
  {"a*?|b", "", "ab", 50, ""},
};

#define NUM_CASES (sizeof(CASES) / sizeof(CASES[0]))

static const ink_engine_t ENGINES[] = {INK_ENGINE_AUTO, INK_ENGINE_DFA, INK_ENGINE_BACKTRACK};

#define NUM_ENGINES (sizeof(ENGINES) / sizeof(ENGINES[0]))

typedef struct {
  size_t* captures;
  size_t len;
  size_t cap;
  nk_error_t err;
} series_t;

static nk_program_t* compile(const char* source) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return NULL;
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = 0;
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const uint8_t* bytes = (const uint8_t*)source;
  nk_error_t err = nk_pattern_new(bytes, strlen(source), &nk_encoding_utf_8, options, cache, NULL, &pattern, &program);
  if (err == NK_SUCCESS && program == NULL) {
    err = nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &program);
  }
  CHECK_EQ(err, NK_SUCCESS, "the program of %s", source);
  nk_pattern_free(pattern);
  nk_encoding_cache_free(cache);
  return program;
}

static char* string_of(const series_case_t* c, size_t* len) {
  size_t head = strlen(c->head);
  size_t unit = strlen(c->unit);
  size_t tail = strlen(c->tail);
  *len = head + unit * c->times + tail;
  char* str = test_xmalloc(*len + 1);
  memcpy(str, c->head, head);
  for (size_t i = 0; i < c->times; i++) {
    memcpy(str + head + i * unit, c->unit, unit);
  }
  memcpy(str + head + unit * c->times, c->tail, tail + 1);
  return str;
}

static void push(series_t* s, const size_t* captures, size_t n) {
  if (s->len + n > s->cap) {
    s->cap = s->cap == 0 ? 64 : s->cap * 2;
    while (s->cap < s->len + n) {
      s->cap *= 2;
    }
    s->captures = test_xrealloc(s->captures, s->cap * sizeof(size_t));
  }
  memcpy(s->captures + s->len, captures, n * sizeof(size_t));
  s->len += n;
}

static series_t run_series(const nk_program_t* program, ink_engine_t engine, const uint8_t* str, size_t len) {
  size_t n = 2 * (nk_program_num_captures(program) + 1);
  nk_span_t captures[MAX_CAPTURES];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  series_t s = {0};
  nk_match_iter_t iter;
  nk_match_iter_init(&iter, program, NULL, NULL, str, len, (nk_span_t){0, len}, false);
  ink_match_state_set_engine(ink_match_iter_state(&iter), engine);
  nk_error_t err = nk_match_iter_next(&iter, &match, &matched);
  while (err == NK_SUCCESS && matched && s.len <= n * (len + 1)) {
    push(&s, &captures[0].begin, n);
    err = nk_match_iter_next(&iter, &match, &matched);
  }
  nk_match_iter_destroy(&iter);
  s.err = err;
  return s;
}

static void check_series(const nk_program_t* program, const series_case_t* c, const char* str, size_t len) {
  series_t expected = run_series(program, INK_ENGINE_BACKTRACK, (const uint8_t*)str, len);
  CHECK_EQ(expected.err, NK_SUCCESS, "/%s/ on %s", c->pattern, c->unit);
  for (size_t e = 0; e < NUM_ENGINES; e++) {
    if (ENGINES[e] == INK_ENGINE_BACKTRACK) {
      continue;
    }
    series_t actual = run_series(program, ENGINES[e], (const uint8_t*)str, len);
    CHECK_EQ(actual.err, NK_SUCCESS, "/%s/ on %s by the engine %d", c->pattern, c->unit, (int)ENGINES[e]);
    CHECK(
      actual.len == expected.len && memcmp(actual.captures, expected.captures, actual.len * sizeof(size_t)) == 0,
      "/%s/ on %s by the engine %d: the matches",
      c->pattern,
      c->unit,
      (int)ENGINES[e]
    );
    free(actual.captures);
  }
  free(expected.captures);
}

static void test_same_matches(const void* arg) {
  (void)arg;
  for (size_t i = 0; i < NUM_CASES; i++) {
    const series_case_t* c = &CASES[i];
    nk_program_t* program = compile(c->pattern);
    if (program == NULL) {
      continue;
    }
    CHECK(nk_program_num_captures(program) < MAX_CAPTURES, "/%s/: the captures", c->pattern);
    size_t len;
    char* str = string_of(c, &len);
    check_series(program, c, str, len);
    if (CHECK(nk_program_complete(program), "/%s/: completed", c->pattern)) {
      check_series(program, c, str, len);
    }
    free(str);
    nk_program_free(program);
  }
}

void engine_dfa_series_register(test_add_fn_t add) {
  add("engine_dfa_series/same_matches", test_same_matches, NULL);
}
