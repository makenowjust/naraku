#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/nfa.h>
#include <naraku/internal/engine/state.h>

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NONE SIZE_MAX

static nk_program_t* compile_with(const char* source, nk_pattern_options_t options) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_pattern_t* pattern = NULL;
  nk_program_t* program = NULL;
  const uint8_t* bytes = (const uint8_t*)source;
  nk_error_t err =
    cache == NULL ? NK_ERR_MEMORY_ALLOCATION_FAILED
                  : nk_pattern_new(bytes, strlen(source), &nk_encoding_utf_8, options, cache, NULL, &pattern, &program);
  if (err == NK_SUCCESS && program == NULL) {
    err = nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &program);
  }
  CHECK_EQ(err, NK_SUCCESS, "the program of %s", source);
  nk_pattern_free(pattern);
  nk_encoding_cache_free(cache);
  return program;
}

static nk_error_t
search_from(ink_match_state_t* state, const uint8_t* str, size_t len, size_t start, nk_match_t* match, bool* matched) {
  return ink_match_by_state(state, NULL, str, len, (nk_span_t){start, len}, false, match, matched);
}

static nk_program_t* compile(const char* source) {
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = 0;
  return compile_with(source, options);
}

static bool within_limits(const ink_program_cache_t* cache) {
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    if (cache->dfas[r].bytes > cache->dfas[r].limit) {
      return false;
    }
  }
  return cache->classes.bytes <= cache->classes.limit;
}

static size_t cache_size(const ink_program_cache_t* cache) {
  size_t size = sizeof(ink_program_cache_t) + cache->classes.bytes;
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    size += cache->dfas[r].bytes;
  }
  return size;
}

typedef struct {
  const char* pattern;
  const char* str;
  size_t begin;
  size_t end;
} search_case_t;

static const search_case_t CASES[] = {
  {"(?:a|b)*a(?:a|b){3}", "bbabab", 0, 6},
  {"(?:a|b)*a(?:a|b){3}", "bbbbbab", NONE, NONE},
  {"ab+c", "xxabxabbbcx", 5, 10},
  {"\\bfoo\\w*", "afoo foobar", 5, 11},
  {"[\xCE\xB1-\xCF\x89]+", "ab\xCE\xB3\xCE\xB4\xCE\xB5z", 2, 8},
  {"\\A(?~ab)", "xxaab", 0, 4},
  {"(**no_backtrack)(a|b)*c", "xababc", 1, 6},
  {"(**no_backtrack)x(a|b)*c$", "xab\nxababc", 4, 10},
};

static const ink_engine_t ENGINES[] = {INK_ENGINE_AUTO, INK_ENGINE_DFA, INK_ENGINE_PIKE};

#define NUM_CASES (sizeof(CASES) / sizeof(CASES[0]))
#define NUM_ENGINES (sizeof(ENGINES) / sizeof(ENGINES[0]))

static void check_case(const nk_program_t* program, ink_engine_t engine, const search_case_t* c, const char* how) {
  const uint8_t* str = (const uint8_t*)c->str;
  size_t len = strlen(c->str);
  nk_span_t captures[4];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  ink_match_state_t state;
  ink_match_state_init(&state, program, NULL);
  ink_match_state_set_engine(&state, engine);
  nk_error_t err = search_from(&state, str, len, 0, &match, &matched);
  ink_match_state_destroy(&state);
  CHECK_EQ(err, NK_SUCCESS, "/%s/ %s by the engine %d", c->pattern, how, (int)engine);
  if (
    CHECK_EQ(matched, c->begin != NONE, "/%s/ %s by the engine %d: matched", c->pattern, how, (int)engine) && matched
  ) {
    CHECK_EQ(captures[0].begin, c->begin, "/%s/ %s by the engine %d: the beginning", c->pattern, how, (int)engine);
    CHECK_EQ(captures[0].end, c->end, "/%s/ %s by the engine %d: the end", c->pattern, how, (int)engine);
  }
  ink_match_state_t exists;
  ink_match_state_init(&exists, program, NULL);
  ink_match_state_set_engine(&exists, engine);
  err = ink_match_by_state(&exists, NULL, str, len, (nk_span_t){0, len}, false, NULL, &matched);
  ink_match_state_destroy(&exists);
  CHECK_EQ(err, NK_SUCCESS, "/%s/ %s by the engine %d: the existence", c->pattern, how, (int)engine);
  CHECK_EQ(matched, c->begin != NONE, "/%s/ %s by the engine %d: exists", c->pattern, how, (int)engine);
  if (c->begin != NONE) {
    ink_match_state_t at;
    ink_match_state_init(&at, program, NULL);
    ink_match_state_set_engine(&at, engine);
    err = ink_match_by_state(&at, NULL, str, len, (nk_span_t){c->begin, c->begin}, false, &match, &matched);
    ink_match_state_destroy(&at);
    CHECK(
      err == NK_SUCCESS && matched && captures[0].end == c->end,
      "/%s/ %s by the engine %d: at",
      c->pattern,
      how,
      (int)engine
    );
    ink_match_state_t back;
    ink_match_state_init(&back, program, NULL);
    ink_match_state_set_engine(&back, engine);
    err = ink_match_backward_by_state(&back, NULL, str, len, (nk_span_t){0, len}, false, &match, &matched);
    ink_match_state_destroy(&back);
    CHECK(err == NK_SUCCESS && matched, "/%s/ %s by the engine %d: backward", c->pattern, how, (int)engine);
  }
}

static void test_shared_by_the_matchings(const void* arg) {
  (void)arg;
  for (size_t i = 0; i < NUM_CASES; i++) {
    nk_program_t* program = compile(CASES[i].pattern);
    if (program == NULL) {
      continue;
    }
    const ink_program_cache_t* first = NULL;
    for (int round = 0; round < 3; round++) {
      for (size_t e = 0; e < NUM_ENGINES; e++) {
        check_case(program, ENGINES[e], &CASES[i], round == 0 ? "in the first round" : "in a later round");
      }
      if (round == 0) {
        first = program->cache;
      }
    }
    CHECK(program->cache == first, "/%s/: the cache of the first round kept", CASES[i].pattern);
    CHECK(first == NULL || within_limits(first), "/%s/: the cache within its limits", CASES[i].pattern);
    nk_program_free(program);
  }
}

static void test_at_the_limit(const void* arg) {
  (void)arg;
  static const size_t limits[] = {0, 64, 256, 1024, 4096};
  for (size_t l = 0; l < sizeof(limits) / sizeof(limits[0]); l++) {
    for (size_t i = 0; i < NUM_CASES; i++) {
      nk_pattern_options_t options = nk_pattern_options_default();
      options.match_options.upgrade_len = 0;
      options.parser_options.limits.max_dfa_cache_size = limits[l];
      options.parser_options.limits.max_pike_cache_size = limits[l];
      nk_program_t* program = compile_with(CASES[i].pattern, options);
      if (program == NULL) {
        continue;
      }
      char how[64];
      snprintf(how, sizeof(how), "within %zu bytes", limits[l]);
      for (int round = 0; round < 2; round++) {
        for (size_t e = 0; e < NUM_ENGINES; e++) {
          check_case(program, ENGINES[e], &CASES[i], how);
        }
      }
      const ink_program_cache_t* cache = program->cache;
      for (size_t r = 0; cache != NULL && r < INK_DFA_ROLES; r++) {
        size_t bytes = cache->dfas[r].bytes;
        CHECK(bytes <= limits[l], "/%s/ %s: %zu bytes of the DFA %zu", CASES[i].pattern, how, bytes, r);
      }
      size_t bytes = cache != NULL ? cache->classes.bytes : 0;
      CHECK(bytes <= limits[l], "/%s/ %s: %zu bytes of the table of the Pike VM", CASES[i].pattern, how, bytes);
      nk_program_free(program);
    }
  }
}

static size_t end_after_last_a(const uint8_t* str, size_t len, size_t n) {
  for (size_t k = len < n + 1 ? 0 : len - n; k > 0; k--) {
    if (str[k - 1] == 'a') {
      return k + n;
    }
  }
  return NONE;
}

static void fill_ab(test_rng_t* rng, uint8_t* str, size_t len) {
  for (size_t j = 0; j < len; j++) {
    str[j] = test_rng_below(rng, 2) == 0 ? 'a' : 'b';
  }
}

static void fill_periodic_ab(test_rng_t* rng, size_t period, uint8_t* str, size_t len) {
  fill_ab(rng, str, period < len ? period : len);
  for (size_t j = period; j < len; j++) {
    str[j] = str[j - period];
  }
}

static size_t search_end(
  const nk_program_t* program,
  const nk_match_settings_t* settings,
  ink_engine_t engine,
  const uint8_t* str,
  size_t len,
  uint32_t* used,
  size_t* group_end
) {
  nk_span_t captures[2] = {{NONE, NONE}, {NONE, NONE}};
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  ink_match_state_t state;
  ink_match_state_init(&state, program, settings);
  ink_match_state_set_engine(&state, engine);
  nk_error_t err = search_from(&state, str, len, 0, &match, &matched);
  if (used != NULL) {
    *used |= ink_match_state_engines_used(&state);
  }
  ink_match_state_destroy(&state);
  if (group_end != NULL) {
    *group_end = matched && nk_program_num_captures(program) > 0 ? captures[1].end : NONE;
  }
  if (err != NK_SUCCESS) {
    return NONE - 1;
  }
  return matched && captures[0].begin == 0 ? captures[0].end : NONE;
}

#define DFA_ONLY (1U << INK_ENGINE_DFA)

static void test_dfa_after_the_drops(const void* arg) {
  (void)arg;
  static const char* const sources[] = {
    "(**max_dfa_cache_size=8192)(?:a|b)*a(?:a|b){6}",
    "(?:a|b)*a(?:a|b){6}",
  };
  uint8_t str[400];
  for (size_t s = 0; s < 2; s++) {
    nk_program_t* program = compile(sources[s]);
    if (program == NULL) {
      continue;
    }
    test_rng_t rng = test_rng_new(s + 1);
    for (int round = 0; round < 20; round++) {
      fill_periodic_ab(&rng, test_rng_range(&rng, 1, 12), str, sizeof(str));
      uint32_t used = 0;
      size_t end = search_end(program, NULL, INK_ENGINE_AUTO, str, sizeof(str), &used, NULL);
      CHECK_EQ(end, end_after_last_a(str, sizeof(str), 6), "%s: the round %d", sources[s], round);
      CHECK_EQ(used, DFA_ONLY, "%s: the DFA alone in the round %d", sources[s], round);
    }
    if (CHECK(program->cache != NULL, "%s: the cache", sources[s])) {
      const ink_dfa_t* forward = &program->cache->dfas[INK_DFA_FORWARD];
      if (s == 0) {
        CHECK(forward->bytes <= 8192, "%s: within the limit", sources[s]);
        CHECK(forward->drops > 0, "%s: dropped", sources[s]);
      } else {
        CHECK_EQ(forward->drops, 0, "%s: nothing dropped", sources[s]);
      }
    }
    nk_program_free(program);
  }
}

static void test_dfa_drops_only_its_states(const void* arg) {
  (void)arg;
  nk_program_t* program = compile("(**max_dfa_cache_size=4096)(**no_backtrack)c((?:a|b)*a)(?:a|b){6}");
  if (program == NULL) {
    return;
  }
  uint8_t str[3 + 400];
  memcpy(str, "cxc", 3);
  test_rng_t rng = test_rng_new(4);
  for (int round = 0; round < 20; round++) {
    fill_periodic_ab(&rng, test_rng_range(&rng, 1, 12), str + 3, sizeof(str) - 3);
    size_t expected = end_after_last_a(str, sizeof(str), 6);
    nk_span_t captures[2] = {{NONE, NONE}, {NONE, NONE}};
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    nk_error_t err = search_from(&state, str, sizeof(str), 0, &match, &matched);
    uint32_t used = ink_match_state_engines_used(&state);
    ink_match_state_destroy(&state);
    CHECK(err == NK_SUCCESS && matched == (expected != NONE), "the match of the round %d", round);
    if (matched) {
      CHECK(captures[0].begin == 2 && captures[0].end == expected, "the range of the round %d", round);
      CHECK_EQ(captures[1].end, expected - 6, "the group of the round %d", round);
      CHECK_EQ(used, DFA_ONLY | 1U << INK_ENGINE_PIKE, "by the DFAs and the Pike VM in the round %d", round);
    }
  }
  const ink_program_cache_t* cache = program->cache;
  if (CHECK(cache != NULL, "the cache")) {
    const ink_dfa_t* forward = &cache->dfas[INK_DFA_FORWARD];
    const ink_dfa_t* reverse = &cache->dfas[INK_DFA_REVERSE];
    CHECK(forward->drops > 0 && forward->bytes <= 4096, "the forward DFA dropped its states within its limit");
    CHECK(reverse->num_states > 1 && reverse->drops == 0, "the states of the reverse DFA kept");
    CHECK(cache->classes.num_rows > 0 && cache->classes.drops == 0, "the rows of the Pike VM kept");
  }
  nk_program_free(program);
}

static void check_rows(const nk_program_t* program, const char* how) {
  static const struct {
    const char* str;
    size_t captures[4];
  } cases[] = {
    {"a1b2c3d4e5f6g7h8z", {0, 17, 16, 17}},
    {"xxh8g7f6e5d4c3b2a1zz", {2, 19, 18, 19}},
    {"a1b2c3d4e5f6g7h8", {NONE, NONE, NONE, NONE}},
  };
  for (int round = 0; round < 3; round++) {
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
      nk_span_t captures[2] = {{NONE, NONE}, {NONE, NONE}};
      nk_match_t match = {.captures = captures, .tried_at = 0};
      bool matched = false;
      ink_match_state_t state;
      ink_match_state_init(&state, program, NULL);
      ink_match_state_set_engine(&state, INK_ENGINE_PIKE);
      const uint8_t* str = (const uint8_t*)cases[i].str;
      nk_error_t err = search_from(&state, str, strlen(cases[i].str), 0, &match, &matched);
      ink_match_state_destroy(&state);
      bool expected = cases[i].captures[0] != NONE;
      CHECK(err == NK_SUCCESS && matched == expected, "%s: the match of %s", how, cases[i].str);
      if (matched) {
        CHECK(memcmp(captures, cases[i].captures, sizeof(captures)) == 0, "%s: the groups of %s", how, cases[i].str);
      }
    }
  }
}

static void test_pike_rows_within_the_limit(const void* arg) {
  (void)arg;
  const char* source = "(**no_backtrack)(?:a1|b2|c3|d4|e5|f6|g7|h8)*(z)";
  nk_program_t* program = compile(source);
  if (program == NULL) {
    return;
  }
  size_t count = program->body->alphabet.num_classes;
  size_t row = (program->body->nfa.num_states / 64 + 1) * sizeof(uint64_t);
  check_rows(program, "the default limit");
  const ink_program_cache_t* cache = program->cache;
  if (CHECK(cache != NULL, "the default limit: the cache")) {
    CHECK(cache->classes.cap_rows == count && cache->classes.drops == 0, "the default limit: a row for each class");
  }
  nk_program_free(program);
  size_t two_rows = count * sizeof(uint32_t) + 2 * row;
  const size_t limits[] = {two_rows, 1};
  for (size_t l = 0; l < 2; l++) {
    size_t limit = limits[l];
    nk_pattern_options_t options = nk_pattern_options_default();
    options.match_options.upgrade_len = 0;
    options.parser_options.limits.max_pike_cache_size = limit;
    program = compile_with(source, options);
    if (program != NULL) {
      char how[64];
      snprintf(how, sizeof(how), "within %zu bytes", limit);
      check_rows(program, how);
      if (!CHECK(program->cache != NULL, "%s: the cache", how)) {
        nk_program_free(program);
        continue;
      }
      const ink_pike_classes_t* classes = &program->cache->classes;
      CHECK(classes->bytes <= limit, "%s: %zu bytes", how, classes->bytes);
      if (limit == two_rows) {
        CHECK(classes->cap_rows == 2 && classes->drops > 0, "%s: the rows dropped and made again", how);
      } else {
        CHECK(classes->rows == NULL, "%s: no table", how);
      }
    }
    nk_program_free(program);
  }
}

static void test_early_drops(const void* arg) {
  (void)arg;
  const char* source = "(**max_dfa_cache_size=4096)(?:a|b)*a(?:a|b){12}";
  nk_program_t* program = compile(source);
  if (program == NULL) {
    return;
  }
  uint8_t str[4000];
  test_rng_t rng = test_rng_new(3);
  for (int round = 0; round < 5; round++) {
    fill_ab(&rng, str, sizeof(str));
    uint32_t used = 0;
    size_t end = search_end(program, NULL, INK_ENGINE_AUTO, str, sizeof(str), &used, NULL);
    CHECK_EQ(end, end_after_last_a(str, sizeof(str), 12), "the round %d", round);
    CHECK_EQ(used, DFA_ONLY | 1U << INK_ENGINE_BACKTRACK, "the DFA gave up in the round %d", round);
  }
  CHECK(program->cache != NULL && program->cache->dfas[INK_DFA_FORWARD].bytes <= 4096, "within the limit");
  nk_program_free(program);
}

static void test_limits_of_the_pattern(const void* arg) {
  (void)arg;
  nk_program_t* program = compile("(**max_dfa_cache_size=200)(**max_pike_cache_size=300)a");
  if (program != NULL) {
    CHECK_EQ(program->max_dfa_cache_size, 200, "the DFAs lowered by the switch");
    CHECK_EQ(program->max_pike_cache_size, 300, "the Pike VM lowered by the switch");
    ink_program_cache_t* cache = NULL;
    if (CHECK_EQ(ink_program_cache_of(program, &cache), NK_SUCCESS, "the cache")) {
      for (size_t r = 0; r < INK_DFA_ROLES; r++) {
        CHECK_EQ(cache->dfas[r].limit, 200, "the limit of the DFA %zu", r);
      }
      CHECK_EQ(cache->classes.limit, 300, "the limit of the table of the Pike VM");
    }
    nk_program_free(program);
  }
  nk_pattern_options_t options = nk_pattern_options_default();
  options.parser_options.limits.max_dfa_cache_size = 100;
  options.parser_options.limits.max_pike_cache_size = 150;
  program = compile_with("(**max_dfa_cache_size=200)(**max_pike_cache_size=300)a", options);
  if (program != NULL) {
    CHECK_EQ(program->max_dfa_cache_size, 100, "the limit of the DFAs of the host");
    CHECK_EQ(program->max_pike_cache_size, 150, "the limit of the Pike VM of the host");
    nk_program_free(program);
  }
  program = compile("a");
  if (program != NULL) {
    CHECK_EQ(program->max_dfa_cache_size, NK_DEFAULT_MAX_DFA_CACHE_SIZE, "the default of the DFAs");
    CHECK_EQ(program->max_pike_cache_size, NK_DEFAULT_MAX_PIKE_CACHE_SIZE, "the default of the Pike VM");
    nk_program_free(program);
  }
}

static uint32_t num_classes_of(const char* source) {
  nk_program_t* program = compile(source);
  uint32_t num_classes = program != NULL ? ink_program_body(program)->alphabet.num_classes : UINT32_MAX;
  nk_program_free(program);
  return num_classes;
}

static uint32_t num_classes_of_codes(size_t count) {
  size_t size = count * 9 + 1;
  char* source = malloc(size);
  if (!CHECK(source != NULL, "the source of %zu codes", count)) {
    return UINT32_MAX;
  }
  size_t len = 0;
  for (size_t i = 0; i < count; i++) {
    len += (size_t)snprintf(source + len, size - len, "\\x{%X}", (unsigned)(0x1000 + 2 * i));
  }
  uint32_t num_classes = num_classes_of(source);
  free(source);
  return num_classes;
}

static void test_alphabet_at_the_most_classes(const void* arg) {
  (void)arg;
  CHECK_EQ(num_classes_of_codes(1021), 1024u, "within the most classes");
  CHECK_EQ(num_classes_of_codes(1022), 0u, "above the most classes");
}

static size_t fill_block(uint8_t* str, size_t candidates, size_t gap) {
  for (size_t k = 0; k < candidates; k++) {
    memcpy(str + 3 * k, "abx", 3);
  }
  memset(str + 3 * candidates, 'x', gap);
  memcpy(str + 3 * candidates + gap, "abbc", 4);
  return 3 * candidates + gap + 4;
}

static nk_error_t search_by_dfa(
  const nk_program_t* program,
  const nk_match_settings_t* settings,
  const uint8_t* str,
  size_t len,
  size_t from,
  nk_span_t* captures,
  bool* matched,
  uint32_t* used
) {
  nk_match_t match = {.captures = captures, .tried_at = 0};
  ink_match_state_t state;
  ink_match_state_init(&state, program, settings);
  ink_match_state_set_engine(&state, INK_ENGINE_DFA);
  nk_error_t err = search_from(&state, str, len, from, &match, matched);
  *used = ink_match_state_engines_used(&state);
  ink_match_state_destroy(&state);
  return err;
}

static void test_pauses_and_resumes_skipping(const void* arg) {
  (void)arg;
  nk_program_t* program = compile("ab+c");
  if (program == NULL) {
    return;
  }
  static const size_t gaps[] = {0, 1000, 100000, 0, 300000, 70000, 5};
  size_t num_gaps = sizeof(gaps) / sizeof(gaps[0]);
  size_t ends[sizeof(gaps) / sizeof(gaps[0])];
  size_t size = 0;
  for (size_t i = 0; i < num_gaps; i++) {
    size += 3 * 100 + gaps[i] + 4;
  }
  uint8_t* str = malloc(size);
  if (CHECK(str != NULL, "the string")) {
    size_t len = 0;
    for (size_t i = 0; i < num_gaps; i++) {
      len += fill_block(str + len, 100, gaps[i]);
      ends[i] = len;
    }
    size_t from = 0;
    for (size_t i = 0; i <= num_gaps; i++) {
      nk_span_t captures[1];
      bool matched = false;
      uint32_t used = 0;
      CHECK_EQ(
        search_by_dfa(program, NULL, str, len, from, captures, &matched, &used),
        NK_SUCCESS,
        "the search %zu",
        i
      );
      CHECK_EQ(used, DFA_ONLY, "by the DFA in the search %zu", i);
      if (i == num_gaps) {
        CHECK(!matched, "no match after the last block");
      } else if (CHECK(matched, "the match of the block %zu", i)) {
        CHECK(
          captures[0].begin == ends[i] - 4 && captures[0].end == ends[i],
          "the range of the match of the block %zu",
          i
        );
        from = captures[0].end;
      }
    }
  }
  free(str);
  nk_program_free(program);
}

static bool count_interrupts(void* user_data) {
  (*(size_t*)user_data)++;
  return false;
}

static void check_skips_over_the_gap(const nk_program_t* program, const uint8_t* str, size_t len, const char* how) {
  size_t interrupts = 0;
  nk_match_settings_t settings = {.interrupt_check = count_interrupts, .interrupt_data = &interrupts};
  nk_span_t captures[1];
  bool matched = false;
  uint32_t used = 0;
  nk_error_t err = search_by_dfa(program, &settings, str, len, 0, captures, &matched, &used);
  CHECK(err == NK_SUCCESS && matched, "the match %s", how);
  CHECK(captures[0].begin == len - 4 && captures[0].end == len, "the range of the match %s", how);
  CHECK_EQ(used, DFA_ONLY, "by the DFA %s", how);
  CHECK(interrupts <= 1, "the prefilter passes over the gap %s: %zu interrupt points", how, interrupts);
}

static void test_skips_again_after_dense_candidates(const void* arg) {
  (void)arg;
  nk_program_t* program = compile("ab+c");
  if (program == NULL) {
    return;
  }
  size_t gap = (size_t)2 << 20;
  uint8_t* str = malloc(3 * 100 + gap + 4);
  if (CHECK(str != NULL, "the string")) {
    size_t len = fill_block(str, 100, gap);
    check_skips_over_the_gap(program, str, len, "after the dense candidates");
    len = fill_block(str, 100, 0);
    nk_span_t captures[1];
    bool matched = false;
    uint32_t used = 0;
    nk_error_t err = search_by_dfa(program, NULL, str, len, 0, captures, &matched, &used);
    CHECK(err == NK_SUCCESS && matched && captures[0].end == len, "the match after the dense candidates alone");
    len = fill_block(str, 10, gap);
    check_skips_over_the_gap(program, str, len, "in the search after the dense candidates alone");
  }
  free(str);
  nk_program_free(program);
}

static void test_pauses_double_while_skips_are_short(const void* arg) {
  (void)arg;
  static const size_t pauses[] = {0, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 4096};
  size_t shorts = 0;
  for (size_t i = 0; i < sizeof(pauses) / sizeof(pauses[0]); i++) {
    shorts = ink_dfa_short_skips(shorts, i + 5);
    CHECK_EQ(ink_dfa_pause(shorts), pauses[i], "the pause after the short skip %zu", i);
  }
  shorts = ink_dfa_short_skips(shorts, 16);
  CHECK_EQ(ink_dfa_pause(shorts), 0, "no pause after a long skip");
  shorts = ink_dfa_short_skips(shorts, 0);
  CHECK_EQ(ink_dfa_pause(shorts), 0, "no pause after a short skip after the long one");
  shorts = ink_dfa_short_skips(shorts, 15);
  CHECK_EQ(ink_dfa_pause(shorts), 16, "the pause after two short skips after the long one");
}

static void test_skips_by_the_prefilter(const void* arg) {
  (void)arg;
  static const struct {
    const char* source;
    const char* str;
    bool weak;
    bool skips;
  } cases[] = {
    {"[A-Za-z]{8,13}", "it is extraordinary", true, false},
    {"\\p{L}{8,13}", "it is extraordinary", true, false},
    {"\\w+\\s+Holmes", "said Sherlock Holmes", true, true},
    {"(?:[A-Z][a-z]+\\s*){3}", "to Mr Sherlock Holmes", false, true},
    {"[a-q][^u-z]{3}x", "the box of a fox", false, true},
    {"Holmes[.,]", "said Sherlock Holmes.", false, true},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile(cases[i].source);
    if (program == NULL) {
      continue;
    }
    CHECK_EQ(ink_program_body(program)->prefilter_weak, cases[i].weak, "the prefilter of %s", cases[i].source);
    const uint8_t* str = (const uint8_t*)cases[i].str;
    nk_span_t captures[1];
    bool matched = false;
    uint32_t used = 0;
    nk_error_t err = search_by_dfa(program, NULL, str, strlen(cases[i].str), 0, captures, &matched, &used);
    CHECK(err == NK_SUCCESS && matched, "the match of %s", cases[i].source);
    CHECK_EQ(used, DFA_ONLY, "%s by the DFA", cases[i].source);
    CHECK(
      program->cache != NULL && program->cache->dfas[INK_DFA_FORWARD].skips == cases[i].skips,
      "the DFA of %s skips by the prefilter",
      cases[i].source
    );
    nk_program_free(program);
  }
}

static void test_reads_characters_of_two_bytes(const void* arg) {
  (void)arg;
  nk_program_t* program = compile("\\p{Cyrillic}+\\d");
  if (program == NULL) {
    return;
  }
  static const struct {
    const char* str;
    size_t begin;
    size_t end;
  } cases[] = {
    {"ab \320\264\320\276\320\2741 x", 3, 10},
    {"\320\264\320\276 \320\274\320\2762", 5, 10},
    {"\320\264\320x \320\2749\303\251", 5, 8},
    {"\303\251\320\274\320\276\320\274\320\276\320\274\320\276\320\274\320\2760", 2, 19},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_span_t captures[1];
    bool matched = false;
    uint32_t used = 0;
    const uint8_t* str = (const uint8_t*)cases[i].str;
    nk_error_t err = search_by_dfa(program, NULL, str, strlen(cases[i].str), 0, captures, &matched, &used);
    CHECK(err == NK_SUCCESS && matched, "the match in the string %zu", i);
    CHECK(
      captures[0].begin == cases[i].begin && captures[0].end == cases[i].end,
      "the range of the match in the string %zu",
      i
    );
    CHECK_EQ(used, DFA_ONLY, "by the DFA in the string %zu", i);
  }
  nk_program_free(program);
}

static void test_reads_utf_8_by_bytes(const void* arg) {
  (void)arg;
  static const struct {
    const char* source;
    const char* str;
    size_t begin;
    size_t end;
    bool bytes;
  } cases[] = {
    {"\\p{Han}+\\p{Hiragana}", "ab cd", NONE, NONE, false},
    {"\\p{Han}+\\p{Hiragana}",
     "x\346\274\242\345\255\227\346\274\242\345\255\227\346\274\242\345\255\227\346\274\242\345\255\227x\346\274\242"
     "\345\255\227\346\274\242\345\255\227\346\274\242\345\255\227\346\274\242\345\255\227\343\201\213y",
     26,
     53,
     true},
    {"(?u)\\b\\w{10}\\b",
     "\321\201\320\273\320\276\320\262\320\276 \321\201\320\273\320\276\320\262\320\276 "
     "\321\201\320\273\320\276\320\262\320\276 \321\201\320\273\320\276\320\262\320\276 "
     "\321\201\320\273\320\276\320\262\320\276 \321\201\320\273\320\276\320\262\320\276 "
     "\321\201\320\273\320\276\320\262\320\276 \321\201\320\273\320\276\320\262\320\276 "
     "\321\201\320\273\320\276\320\262\320\276\321\201\320\273\320\276\320\262\320\276",
     88,
     108,
     true},
    {"[^a\\p{Greek}]+b",
     "\303\251a\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\360\237"
     "\230\200b",
     3,
     32,
     true},
    {"[^a]+b",
     "\303\251a\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\360\237"
     "\230\200b",
     3,
     32,
     false},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile(cases[i].source);
    if (program == NULL) {
      continue;
    }
    const uint8_t* str = (const uint8_t*)cases[i].str;
    size_t len = strlen(cases[i].str);
    for (int round = 0; round < 2; round++) {
      nk_span_t captures[1] = {{NONE, NONE}};
      bool matched = false;
      uint32_t used = 0;
      nk_error_t err = search_by_dfa(program, NULL, str, len, 0, captures, &matched, &used);
      CHECK(err == NK_SUCCESS && matched == (cases[i].begin != NONE), "/%s/ %zu: the match", cases[i].source, i);
      CHECK(
        captures[0].begin == cases[i].begin && captures[0].end == cases[i].end,
        "/%s/ %zu: the range",
        cases[i].source,
        i
      );
      CHECK_EQ(used, DFA_ONLY, "/%s/ %zu: by the DFA", cases[i].source, i);
    }
    if (CHECK(program->cache != NULL, "/%s/ %zu: the cache", cases[i].source, i)) {
      const ink_dfa_t* forward = &program->cache->dfas[INK_DFA_FORWARD];
      const ink_dfa_t* reverse = &program->cache->dfas[INK_DFA_REVERSE];
      CHECK_EQ(forward->utf_8 != NULL, cases[i].bytes, "/%s/ %zu: the forward DFA by bytes", cases[i].source, i);
      CHECK_EQ(forward->num_partials > 0, cases[i].bytes, "/%s/ %zu: the forward partials", cases[i].source, i);
      CHECK_EQ(reverse->utf_8 != NULL, cases[i].bytes, "/%s/ %zu: the reverse DFA by bytes", cases[i].source, i);
      CHECK(within_limits(program->cache), "/%s/ %zu: within the limits", cases[i].source, i);
    }
    if (CHECK(nk_program_complete(program), "/%s/ %zu: completed", cases[i].source, i)) {
      CHECK(
        program->cache->dfas[INK_DFA_FORWARD].utf_8 == NULL,
        "/%s/ %zu: completed by characters",
        cases[i].source,
        i
      );
      nk_span_t captures[1] = {{NONE, NONE}};
      bool matched = false;
      uint32_t used = 0;
      nk_error_t err = search_by_dfa(program, NULL, str, len, 0, captures, &matched, &used);
      CHECK(
        err == NK_SUCCESS && matched == (cases[i].begin != NONE) && captures[0].begin == cases[i].begin &&
          captures[0].end == cases[i].end,
        "/%s/ %zu: the match after completed",
        cases[i].source,
        i
      );
    }
    nk_program_free(program);
  }
}

static void test_reads_a_character_cut_at_the_end(const void* arg) {
  (void)arg;
  static const char* const sources[] = {"[^a]+", "[^a\\p{Greek}]+"};
  static const char* const heads[] = {
    "\303\251",
    "\343\201\202",
    "\360\237\230\200",
    "\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202\343\201\202"
  };
  static const char* const cuts[] = {"\303", "\343", "\343\201", "\360", "\360\237", "\360\237\230"};
  for (size_t i = 0; i < sizeof(sources) / sizeof(sources[0]); i++) {
    nk_program_t* program = compile(sources[i]);
    if (program == NULL) {
      continue;
    }
    for (size_t h = 0; h < sizeof(heads) / sizeof(heads[0]); h++) {
      for (size_t c = 0; c < sizeof(cuts) / sizeof(cuts[0]); c++) {
        size_t head_len = strlen(heads[h]);
        size_t len = head_len + strlen(cuts[c]);
        uint8_t* str = malloc(len);
        if (!CHECK(str != NULL, "the string")) {
          continue;
        }
        memcpy(str, heads[h], head_len);
        memcpy(str + head_len, cuts[c], len - head_len);
        for (int round = 0; round < 2; round++) {
          nk_span_t captures[1] = {{NONE, NONE}};
          bool matched = false;
          uint32_t used = 0;
          nk_error_t err = search_by_dfa(program, NULL, str, len, 0, captures, &matched, &used);
          CHECK(err == NK_SUCCESS && matched, "/%s/ %zu %zu: the match", sources[i], h, c);
          CHECK(captures[0].begin == 0 && captures[0].end == len, "/%s/ %zu %zu: the range", sources[i], h, c);
          CHECK_EQ(used, DFA_ONLY, "/%s/ %zu %zu: by the DFA", sources[i], h, c);
        }
        free(str);
      }
    }
    nk_program_free(program);
  }
}

static void test_made_when_a_matching_needs_it(const void* arg) {
  (void)arg;
  static const struct {
    const char* source;
    bool fast_compile;
    ink_engine_t engine;
    const char* str;
    size_t begin;
    size_t end;
    bool made;
  } cases[] = {
    {"a[bc]+d", false, INK_ENGINE_AUTO, "xxabcbd", 2, 7, true},
    {"(a|b)*c", false, INK_ENGINE_PIKE, "xabc", 1, 4, true},
    {"(a|b)+c", true, INK_ENGINE_AUTO, "xxabc", 2, 5, false},
    {"abc", false, INK_ENGINE_AUTO, "xxabc", 2, 5, false},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_pattern_options_t options = nk_pattern_options_default();
    options.match_options.upgrade_len = cases[i].fast_compile ? SIZE_MAX : 0;
    options.match_options.upgrade_ticks = cases[i].fast_compile ? SIZE_MAX : 0;
    nk_program_t* program = compile_with(cases[i].source, options);
    if (program == NULL) {
      continue;
    }
    CHECK(program->cache == NULL, "/%s/: no cache before a matching", cases[i].source);
    size_t size = nk_program_size(program);
    const uint8_t* str = (const uint8_t*)cases[i].str;
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, cases[i].engine);
    nk_error_t err = search_from(&state, str, strlen(cases[i].str), 0, &match, &matched);
    ink_match_state_destroy(&state);
    CHECK(
      err == NK_SUCCESS && matched && captures[0].begin == cases[i].begin && captures[0].end == cases[i].end,
      "/%s/: the match",
      cases[i].source
    );
    CHECK_EQ(program->cache != NULL, cases[i].made, "/%s/: the cache after the matching", cases[i].source);
    size_t expected = program->cache != NULL ? size + cache_size(program->cache) : size;
    CHECK_EQ(nk_program_size(program), expected, "/%s/: the size after the matching", cases[i].source);
    nk_program_free(program);
  }
}

#define THREADS 4
#define ROUNDS 200

typedef struct {
  const char* source;
  uint64_t seed;
  size_t wrong;
  bool compiled;
} worker_t;

static void* run_worker(void* arg) {
  worker_t* w = (worker_t*)arg;
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = 0;
  nk_program_t* program = NULL;
  nk_pattern_t* pattern = NULL;
  nk_encoding_cache_t* encoding_cache = nk_encoding_cache_new();
  const uint8_t* source = (const uint8_t*)w->source;
  if (encoding_cache != NULL) {
    nk_pattern_new(source, strlen(w->source), &nk_encoding_utf_8, options, encoding_cache, NULL, &pattern, &program);
  }
  if (pattern != NULL && program == NULL) {
    nk_program_new(pattern, &nk_encoding_utf_8, encoding_cache, NULL, &program);
  }
  nk_pattern_free(pattern);
  w->compiled = program != NULL;
  test_rng_t rng = test_rng_new(w->seed);
  uint8_t str[256];
  for (size_t i = 0; i < ROUNDS && w->compiled; i++) {
    size_t len = 8 + test_rng_below(&rng, sizeof(str) - 8);
    fill_ab(&rng, str, len);
    size_t expected = end_after_last_a(str, len, 6);
    size_t group_end = NONE;
    size_t end = search_end(program, NULL, ENGINES[i % NUM_ENGINES], str, len, NULL, &group_end);
    bool group_ok = nk_program_num_captures(program) == 0 || group_end == (expected == NONE ? NONE : expected - 6);
    if (end != expected || !group_ok) {
      w->wrong++;
    }
  }
  nk_program_free(program);
  nk_encoding_cache_free(encoding_cache);
  return NULL;
}

static void test_threads(const void* arg) {
  (void)arg;
  static const char* const sources[] = {
    "(?:a|b)*a(?:a|b){6}",
    "(**no_backtrack)((?:a|b)*a)(?:a|b){6}",
    "(**max_dfa_cache_size=8192)(?:a|b)*a(?:a|b){6}",
    "(**max_dfa_cache_size=8192)(**no_backtrack)((?:a|b)*a)(?:a|b){6}",
  };
  for (size_t s = 0; s < sizeof(sources) / sizeof(sources[0]); s++) {
    worker_t workers[THREADS];
    pthread_t threads[THREADS];
    bool started[THREADS];
    for (size_t t = 0; t < THREADS; t++) {
      workers[t] = (worker_t){.source = sources[s], .seed = 100 * s + t, .wrong = 0, .compiled = false};
      started[t] = pthread_create(&threads[t], NULL, run_worker, &workers[t]) == 0;
      CHECK(started[t], "%s: the thread %zu", sources[s], t);
    }
    for (size_t t = 0; t < THREADS; t++) {
      if (started[t]) {
        pthread_join(threads[t], NULL);
        CHECK(workers[t].compiled, "%s: the program of the thread %zu", sources[s], t);
        CHECK_EQ(workers[t].wrong, 0, "%s: the wrong matches of the thread %zu", sources[s], t);
      }
    }
  }
}

typedef struct {
  const nk_program_t* program;
  const nk_match_settings_t* settings;
  ink_engine_t engine;
  test_rng_t rng;
  size_t calls;
  size_t wrong;
  bool upgraded;
} nested_t;

static bool run_nested(void* user_data) {
  nested_t* n = (nested_t*)user_data;
  for (int i = 0; i < 4; i++) {
    uint8_t str[200];
    fill_ab(&n->rng, str, sizeof(str));
    nk_span_t captures[2] = {{NONE, NONE}, {NONE, NONE}};
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, n->program, n->settings);
    ink_match_state_set_engine(&state, i % 2 == 0 ? n->engine : INK_ENGINE_AUTO);
    nk_error_t err = search_from(&state, str, sizeof(str), 0, &match, &matched);
    n->upgraded = n->upgraded || !ink_program_body(n->program)->fast_compile;
    ink_match_state_destroy(&state);
    size_t expected = end_after_last_a(str, sizeof(str), 6);
    if (err != NK_SUCCESS || matched != (expected != NONE) || (matched && captures[0].end != expected)) {
      n->wrong++;
    }
  }
  n->calls++;
  return false;
}

static void test_nested_in_the_interrupt_check(const void* arg) {
  (void)arg;
  static const char* const sources[] = {
    "(?:a|b)*a(?:a|b){6}",
    "(**max_dfa_cache_size=8192)(?:a|b)*a(?:a|b){6}",
  };
  size_t len = (size_t)3 << 18;
  uint8_t* str = malloc(len);
  for (size_t s = 0; s < 2 && str != NULL; s++) {
    nk_program_t* program = compile(sources[s]);
    if (program != NULL) {
      nested_t nested = {.program = program, .engine = INK_ENGINE_DFA, .rng = test_rng_new(7)};
      nk_match_settings_t settings = {.interrupt_check = run_nested, .interrupt_data = &nested};
      test_rng_t rng = test_rng_new(8);
      fill_periodic_ab(&rng, 5, str, len);
      uint32_t used = 0;
      size_t end = search_end(program, &settings, INK_ENGINE_DFA, str, len, &used, NULL);
      CHECK_EQ(end, end_after_last_a(str, len, 6), "%s: the outer match", sources[s]);
      CHECK_EQ(used, DFA_ONLY, "%s: the outer match by the DFA", sources[s]);
      CHECK(nested.calls > 0, "%s: the nested matchings", sources[s]);
      CHECK_EQ(nested.wrong, 0, "%s: the wrong nested matches", sources[s]);
      const ink_program_cache_t* cache = program->cache;
      if (CHECK(cache != NULL, "%s: the cache", sources[s])) {
        CHECK(within_limits(cache), "%s: the cache within its limits", sources[s]);
        if (s == 1) {
          CHECK(cache->dfas[INK_DFA_FORWARD].drops > 0, "%s: dropped", sources[s]);
        }
      }
    }
    nk_program_free(program);
  }
  free(str);
}

static void test_nested_while_skipping(const void* arg) {
  (void)arg;
  static const char* const sources[] = {
    "ab(?:a|b)*a(?:a|b){5}c",
    "(**max_dfa_cache_size=2048)ab(?:a|b)*a(?:a|b){5}c",
  };
  static const char tail[] = "ababbbbbc";
  size_t gap = (size_t)5 << 20;
  size_t len = 3 + gap + sizeof(tail) - 1;
  uint8_t* str = malloc(len);
  if (str == NULL) {
    return;
  }
  memcpy(str, "abx", 3);
  memset(str + 3, 'x', gap);
  memcpy(str + 3 + gap, tail, sizeof(tail) - 1);
  for (size_t s = 0; s < 2; s++) {
    nk_program_t* program = compile(sources[s]);
    if (program != NULL) {
      nested_t nested = {.program = program, .engine = INK_ENGINE_DFA, .rng = test_rng_new(9)};
      nk_match_settings_t settings = {.interrupt_check = run_nested, .interrupt_data = &nested};
      nk_span_t captures[1];
      nk_match_t match = {.captures = captures, .tried_at = 0};
      bool matched = false;
      ink_match_state_t state;
      ink_match_state_init(&state, program, &settings);
      ink_match_state_set_engine(&state, INK_ENGINE_DFA);
      nk_error_t err = search_from(&state, str, len, 0, &match, &matched);
      uint32_t used = ink_match_state_engines_used(&state);
      ink_match_state_destroy(&state);
      CHECK(err == NK_SUCCESS && matched, "%s: the outer match", sources[s]);
      CHECK(captures[0].begin == 3 + gap && captures[0].end == len, "%s: the range of the outer match", sources[s]);
      CHECK_EQ(used, DFA_ONLY, "%s: the outer match by the DFA", sources[s]);
      CHECK(nested.calls > 0 && nested.calls < 5, "%s: the nested matchings in the scan of the prefilter", sources[s]);
      const ink_program_cache_t* cache = program->cache;
      if (CHECK(cache != NULL, "%s: the cache", sources[s])) {
        CHECK(cache->dfas[INK_DFA_FORWARD].skips, "%s: the DFA skips", sources[s]);
        CHECK(within_limits(cache), "%s: the cache within its limits", sources[s]);
      }
    }
    nk_program_free(program);
  }
  free(str);
}

static void test_nested_in_the_pike_vm(const void* arg) {
  (void)arg;
  static const char* const sources[] = {
    "(**no_backtrack)((?:a|b)*a)(?:a|b){6}",
    "(**max_dfa_cache_size=4096)(**no_backtrack)((?:a|b)*a)(?:a|b){6}",
  };
  static const ink_engine_t nested_engines[] = {INK_ENGINE_DFA, INK_ENGINE_PIKE};
  size_t len = (size_t)1 << 17;
  uint8_t* str = malloc(len);
  for (size_t s = 0; s < 2 && str != NULL; s++) {
    for (size_t e = 0; e < 2; e++) {
      nk_program_t* program = compile(sources[s]);
      if (program != NULL) {
        nested_t nested = {.program = program, .engine = nested_engines[e], .rng = test_rng_new(10)};
        nk_match_settings_t settings = {.interrupt_check = run_nested, .interrupt_data = &nested};
        test_rng_t rng = test_rng_new(11);
        fill_ab(&rng, str, len);
        uint32_t used = 0;
        size_t group_end = NONE;
        size_t end = search_end(program, &settings, INK_ENGINE_PIKE, str, len, &used, &group_end);
        size_t expected = end_after_last_a(str, len, 6);
        CHECK_EQ(end, expected, "%s with the nested engine %d: the outer match", sources[s], (int)nested_engines[e]);
        CHECK_EQ(group_end, expected - 6, "%s: the group of the outer match", sources[s]);
        CHECK_EQ(used, 1U << INK_ENGINE_PIKE, "%s: the outer match by the Pike VM", sources[s]);
        CHECK(nested.calls > 0, "%s: the nested matchings", sources[s]);
        CHECK_EQ(nested.wrong, 0, "%s: the wrong nested matches", sources[s]);
        const ink_program_cache_t* cache = program->cache;
        if (CHECK(cache != NULL, "%s: the cache", sources[s])) {
          CHECK(within_limits(cache), "%s: the cache within its limits", sources[s]);
          if (s == 1 && nested_engines[e] == INK_ENGINE_DFA) {
            CHECK(cache->dfas[INK_DFA_FORWARD].drops > 0, "%s: the DFA dropped its states", sources[s]);
          }
          CHECK(cache->classes.rows != NULL, "%s: the table of the Pike VM kept", sources[s]);
          CHECK_EQ(cache->classes.drops, 0, "%s: the rows of the Pike VM kept", sources[s]);
        }
      }
      nk_program_free(program);
    }
  }
  free(str);
}

static void test_nested_upgrade(const void* arg) {
  (void)arg;
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = SIZE_MAX;
  options.match_options.upgrade_ticks = SIZE_MAX;
  nk_program_t* program = compile_with("(?:a|b)*a(?:a|b){6}", options);
  size_t len = (size_t)1 << 16;
  uint8_t* str = malloc(len);
  if (program != NULL && str != NULL) {
    const ink_program_body_t* fast = ink_program_body(program);
    CHECK(fast->fast_compile, "a fast compile");
    nk_match_options_t upgrade = options.match_options;
    upgrade.upgrade_len = 0;
    nk_match_settings_t nested_settings = {.match_options = &upgrade};
    nested_t nested = {
      .program = program,
      .settings = &nested_settings,
      .engine = INK_ENGINE_DFA,
      .rng = test_rng_new(12),
    };
    nk_match_settings_t settings = {.interrupt_check = run_nested, .interrupt_data = &nested};
    test_rng_t rng = test_rng_new(13);
    fill_ab(&rng, str, len);
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, program, &settings);
    nk_error_t err = search_from(&state, str, len, 0, &match, &matched);
    uint32_t used = ink_match_state_engines_used(&state);
    ink_match_state_destroy(&state);
    CHECK(err == NK_SUCCESS && matched && captures[0].end == end_after_last_a(str, len, 6), "the outer match");
    CHECK_EQ(used, 1U << INK_ENGINE_BACKTRACK, "the outer match by the fast compile");
    CHECK(nested.calls > 0 && nested.upgraded, "the nested matching upgraded");
    CHECK_EQ(nested.wrong, 0, "the wrong nested matches");
    CHECK(!ink_program_body(program)->fast_compile && program->fast_compile_body == fast, "upgraded");
    CHECK(
      program->cache != NULL && program->cache->dfas[INK_DFA_FORWARD].prog == ink_program_body(program),
      "the DFA of the full compile"
    );
  }
  free(str);
  nk_program_free(program);
}

typedef struct {
  nk_program_t* program;
  size_t size;
  size_t wrong;
} releaser_t;

static void* run_releaser(void* arg) {
  releaser_t* r = (releaser_t*)arg;
  for (size_t i = 0; i < ROUNDS; i++) {
    nk_program_release_fast_compile(r->program);
    if (nk_program_size(r->program) != r->size) {
      r->wrong++;
    }
  }
  return NULL;
}

static void release_in_threads(nk_program_t* program, const char* when) {
  releaser_t releasers[THREADS];
  pthread_t threads[THREADS];
  bool started[THREADS];
  size_t size = nk_program_size(program);
  for (size_t t = 0; t < THREADS; t++) {
    releasers[t] = (releaser_t){.program = program, .size = size, .wrong = 0};
    started[t] = pthread_create(&threads[t], NULL, run_releaser, &releasers[t]) == 0;
    CHECK(started[t], "%s: the thread %zu", when, t);
  }
  for (size_t t = 0; t < THREADS; t++) {
    if (started[t]) {
      pthread_join(threads[t], NULL);
      CHECK_EQ(releasers[t].wrong, 0, "%s: the sizes in the thread %zu", when, t);
    }
  }
}

static void test_release_fast_compile_in_threads(const void* arg) {
  (void)arg;
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = SIZE_MAX;
  options.match_options.upgrade_ticks = SIZE_MAX;
  nk_program_t* program = compile_with("(?:a|b)*a(?:a|b){6}", options);
  if (program == NULL) {
    return;
  }
  const ink_program_body_t* fast = ink_program_body(program);
  CHECK(fast->fast_compile && !program->head.fast_compile_body_held, "a fast compile");
  release_in_threads(program, "before the upgrade");
  CHECK(ink_program_body(program) == fast && program->fast_compile_body == NULL, "not upgraded by the releases");
  nk_match_options_t upgrade = options.match_options;
  upgrade.upgrade_len = 0;
  nk_match_settings_t settings = {.match_options = &upgrade};
  static const uint8_t str[] = "babbbbbb";
  bool matched = false;
  nk_error_t err = nk_match(program, &settings, NULL, str, sizeof(str) - 1, (nk_span_t){0, 0}, false, NULL, &matched);
  CHECK(err == NK_SUCCESS && matched, "the match that upgrades");
  CHECK(
    !ink_program_body(program)->fast_compile && program->fast_compile_body == fast &&
      program->head.fast_compile_body_held,
    "upgraded"
  );
  size_t size = nk_program_size(program);
  nk_program_release_fast_compile(program);
  CHECK(
    program->fast_compile_body == NULL && !program->head.fast_compile_body_held && nk_program_size(program) < size,
    "released after the upgrade"
  );
  release_in_threads(program, "after the release");
  nk_program_free(program);
}

void engine_program_cache_register(test_add_fn_t add) {
  add("engine_program_cache/shared_by_the_matchings", test_shared_by_the_matchings, NULL);
  add("engine_program_cache/at_the_limit", test_at_the_limit, NULL);
  add("engine_program_cache/dfa_after_the_drops", test_dfa_after_the_drops, NULL);
  add("engine_program_cache/dfa_drops_only_its_states", test_dfa_drops_only_its_states, NULL);
  add("engine_program_cache/pike_rows_within_the_limit", test_pike_rows_within_the_limit, NULL);
  add("engine_program_cache/early_drops", test_early_drops, NULL);
  add("engine_program_cache/limits_of_the_pattern", test_limits_of_the_pattern, NULL);
  add("engine_program_cache/pauses_and_resumes_skipping", test_pauses_and_resumes_skipping, NULL);
  add("engine_program_cache/skips_again_after_dense_candidates", test_skips_again_after_dense_candidates, NULL);
  add("engine_program_cache/pauses_double_while_skips_are_short", test_pauses_double_while_skips_are_short, NULL);
  add("engine_program_cache/skips_by_the_prefilter", test_skips_by_the_prefilter, NULL);
  add("engine_program_cache/reads_characters_of_two_bytes", test_reads_characters_of_two_bytes, NULL);
  add("engine_program_cache/reads_utf_8_by_bytes", test_reads_utf_8_by_bytes, NULL);
  add("engine_program_cache/reads_a_character_cut_at_the_end", test_reads_a_character_cut_at_the_end, NULL);
  add("engine_program_cache/made_when_a_matching_needs_it", test_made_when_a_matching_needs_it, NULL);
  add("engine_program_cache/threads", test_threads, NULL);
  add("engine_program_cache/release_fast_compile_in_threads", test_release_fast_compile_in_threads, NULL);
  add("engine_program_cache/nested_in_the_interrupt_check", test_nested_in_the_interrupt_check, NULL);
  add("engine_program_cache/nested_while_skipping", test_nested_while_skipping, NULL);
  add("engine_program_cache/nested_in_the_pike_vm", test_nested_in_the_pike_vm, NULL);
  add("engine_program_cache/nested_upgrade", test_nested_upgrade, NULL);
  add("engine_program_cache/alphabet_at_the_most_classes", test_alphabet_at_the_most_classes, NULL);
}
