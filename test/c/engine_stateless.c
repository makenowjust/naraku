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

static nk_program_t* compile(const char* source) {
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = 0;
  return compile_with(source, options);
}

#define ABX10 "abxabxabxabxabxabxabxabxabxabx"

typedef struct {
  const char* pattern;
  const char* str;
  size_t begin;
  size_t end;
  bool memo;
} stateless_case_t;

static const stateless_case_t CASES[] = {
  {"\\d{4}-\\d\\d-\\d\\d", "released on 2026-12-10 at noon", 12, 22, false},
  {"\\d{4}-\\d\\d-\\d\\d", "released on the tenth of december", NONE, NONE, false},
  {"(\\w+)@(\\w+)\\.com", "mail me at user@example.com", 11, 27, false},
  {"(?:a|b)*a(?:a|b){3}", "bbabab", 0, 6, false},
  {"(?:a|b)*a(?:a|b){3}", "bbbbbab", NONE, NONE, false},
  {"\\bfoo\\w*", "afoo foobar", 5, 11, false},
  {"[\xCE\xB1-\xCF\x89]+", "ab\xCE\xB3\xCE\xB4\xCE\xB5z", 2, 8, false},
  {"ab+c", ABX10 ABX10 ABX10 "abbc", 90, 94, false},
  {"^ab+c$", "abx\nabbc\nx", 4, 8, false},
  {"(**no_backtrack)(a|b)*c", "xababc", 1, 6, false},
  {"(**no_backtrack)x(a|b)*c$", "xab\nxababc", 4, 10, false},
  {"(a*)\\1b", "xaaaab", 1, 6, false},
  {"a\\X{2}b",
   "xa\xC3\xA9"
   "cb",
   1,
   6,
   false},
  {"\\X", "xy", 0, 1, false},
  {"\\A(?~ab)", "xxaab", 0, 4, false},
  {"\\A.*(?~a.*b)c", "xaxc", 0, 4, true},
  {"\\A.*(?~a.*b)c", "aaaaaaaa", NONE, NONE, true},
  {"(?<=c(?~b.*a).*\\z)", "baaaa", NONE, NONE, true},
};

#define NUM_CASES (sizeof(CASES) / sizeof(CASES[0]))

static const ink_engine_t ENGINES[] = {INK_ENGINE_AUTO, INK_ENGINE_DFA, INK_ENGINE_PIKE, INK_ENGINE_BACKTRACK};

#define NUM_ENGINES (sizeof(ENGINES) / sizeof(ENGINES[0]))

static void set_engine(ink_match_state_t* state, ink_engine_t engine, bool memo) {
  ink_match_state_set_engine(state, engine);
  if (memo) {
    ink_match_state_set_memo_mode(state, INK_MEMO_ALWAYS);
  }
}

static void begin_state(ink_match_state_t* state, const nk_program_t* program, ink_engine_t engine, bool memo) {
  ink_match_state_init(state, program, NULL);
  set_engine(state, engine, memo);
}

static size_t run_case(const nk_program_t* program, const stateless_case_t* c, ink_engine_t engine) {
  const uint8_t* str = (const uint8_t*)c->str;
  size_t len = strlen(c->str);
  nk_span_t captures[3];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  bool expected = c->begin != NONE;
  size_t wrong = 0;
  nk_span_t all = {0, len};
  ink_match_state_t state;
  begin_state(&state, program, engine, c->memo);
  nk_error_t err = ink_match_by_state(&state, NULL, str, len, all, false, &match, &matched);
  ink_match_state_destroy(&state);
  wrong += err != NK_SUCCESS || matched != expected ||
           (matched && (captures[0].begin != c->begin || captures[0].end != c->end));
  begin_state(&state, program, engine, c->memo);
  err = ink_match_by_state(&state, NULL, str, len, all, false, NULL, &matched);
  ink_match_state_destroy(&state);
  wrong += err != NK_SUCCESS || matched != expected;
  begin_state(&state, program, engine, c->memo);
  err = ink_match_backward_by_state(&state, NULL, str, len, all, false, &match, &matched);
  ink_match_state_destroy(&state);
  wrong += err != NK_SUCCESS || matched != expected;
  if (expected) {
    begin_state(&state, program, engine, c->memo);
    nk_span_t at = {c->begin, c->begin};
    err = ink_match_by_state(&state, NULL, str, len, at, false, &match, &matched);
    ink_match_state_destroy(&state);
    wrong += err != NK_SUCCESS || !matched || captures[0].end != c->end;
  }
  nk_match_iter_t iter;
  nk_match_iter_init(&iter, program, NULL, NULL, str, len, all, false);
  set_engine(ink_match_iter_state(&iter), engine, c->memo);
  err = nk_match_iter_next(&iter, &match, &matched);
  size_t found = 0;
  while (err == NK_SUCCESS && matched && found < len + 2) {
    found++;
    err = nk_match_iter_next(&iter, &match, &matched);
  }
  nk_match_iter_destroy(&iter);
  wrong += err != NK_SUCCESS || (found > 0) != expected;
  return wrong;
}

static size_t run_cases(nk_program_t* const* programs, const stateless_case_t* cases, size_t num_cases) {
  size_t wrong = 0;
  for (size_t i = 0; i < num_cases; i++) {
    for (size_t e = 0; e < NUM_ENGINES; e++) {
      wrong += programs[i] != NULL ? run_case(programs[i], &cases[i], ENGINES[e]) : 1;
    }
  }
  return wrong;
}

static size_t run_all(nk_program_t* const* programs) {
  return run_cases(programs, CASES, NUM_CASES);
}

static void* copy_of(const void* items, size_t bytes) {
  if (items == NULL || bytes == 0) {
    return NULL;
  }
  void* copy = test_xmalloc(bytes);
  memcpy(copy, items, bytes);
  return copy;
}

static bool same(const void* a, const void* b, size_t bytes) {
  return (a == NULL) == (b == NULL) && (a == NULL || memcmp(a, b, bytes) == 0);
}

typedef struct {
  nk_program_t program;
  ink_program_cache_t cache;
  size_t size;
  void* states[INK_DFA_ROLES];
  void* trans[INK_DFA_ROLES];
  void* pool[INK_DFA_ROLES];
  void* table[INK_DFA_ROLES];
  void* class_bits[INK_DFA_ROLES];
  void* initial_rows[INK_DFA_ROLES];
  void* rows;
  void* slots;
} snapshot_t;

static size_t states_bytes(const ink_dfa_t* d) {
  return d->cap_states * sizeof(ink_dfa_state_t);
}

static size_t class_bits_bytes(const ink_dfa_t* d) {
  return d->prog != NULL ? d->num_classes * sizeof(uint32_t) : 0;
}

static size_t initial_rows_bytes(const ink_dfa_t* d) {
  size_t per_root = ((size_t)d->num_classes + 1) << ((d->key_mask >> 31) & 1);
  return d->initial_rows != NULL ? d->num_initial_roots * per_root * sizeof(uint32_t) : 0;
}

static size_t rows_bytes(const ink_pike_classes_t* c) {
  return c->cap_rows * c->words * sizeof(uint64_t);
}

static void take_snapshot(const nk_program_t* program, snapshot_t* s) {
  memset(s, 0, sizeof(*s));
  memcpy(&s->program, program, sizeof(*program));
  s->size = nk_program_size(program);
  const ink_program_cache_t* cache = program->cache;
  if (cache == NULL) {
    return;
  }
  memcpy(&s->cache, cache, sizeof(*cache));
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    const ink_dfa_t* d = &cache->dfas[r];
    s->states[r] = copy_of(d->states, states_bytes(d));
    s->trans[r] = copy_of(d->trans, d->trans_cap * sizeof(uint32_t));
    s->pool[r] = copy_of(d->pool, d->pool_cap * sizeof(uint32_t));
    s->table[r] = copy_of(d->table, d->table_cap * sizeof(uint32_t));
    s->class_bits[r] = copy_of(d->class_bits, class_bits_bytes(d));
    s->initial_rows[r] = copy_of(d->initial_rows, initial_rows_bytes(d));
  }
  s->rows = copy_of(cache->classes.rows, rows_bytes(&cache->classes));
  s->slots = copy_of(cache->classes.slots, cache->classes.rows != NULL ? cache->classes.count * sizeof(uint32_t) : 0);
}

static bool same_as_snapshot(const nk_program_t* program, const snapshot_t* s) {
  const ink_program_cache_t* cache = program->cache;
  bool kept = memcmp(&s->program, program, sizeof(*program)) == 0 && s->size == nk_program_size(program);
  if (!kept || cache == NULL) {
    return kept;
  }
  kept = memcmp(&s->cache, cache, sizeof(*cache)) == 0;
  for (size_t r = 0; r < INK_DFA_ROLES && kept; r++) {
    const ink_dfa_t* d = &cache->dfas[r];
    kept = same(s->states[r], d->states, states_bytes(d)) &&
           same(s->trans[r], d->trans, d->trans_cap * sizeof(uint32_t)) &&
           same(s->pool[r], d->pool, d->pool_cap * sizeof(uint32_t)) &&
           same(s->table[r], d->table, d->table_cap * sizeof(uint32_t)) &&
           same(s->class_bits[r], d->class_bits, class_bits_bytes(d)) &&
           same(s->initial_rows[r], d->initial_rows, initial_rows_bytes(d));
  }
  const ink_pike_classes_t* c = &cache->classes;
  return kept && same(s->rows, c->rows, rows_bytes(c)) &&
         same(s->slots, c->slots, c->rows != NULL ? c->count * sizeof(uint32_t) : 0);
}

static void free_snapshot(snapshot_t* s) {
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    free(s->states[r]);
    free(s->trans[r]);
    free(s->pool[r]);
    free(s->table[r]);
    free(s->class_bits[r]);
    free(s->initial_rows[r]);
  }
  free(s->rows);
  free(s->slots);
}

static size_t cache_size(const ink_program_cache_t* cache) {
  size_t size = sizeof(ink_program_cache_t) + cache->classes.bytes;
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    size += cache->dfas[r].bytes;
  }
  return size;
}

static void test_matchings_write_nothing(const void* arg) {
  (void)arg;
  for (int warm = 0; warm < 2; warm++) {
    nk_program_t* programs[NUM_CASES];
    for (size_t i = 0; i < NUM_CASES; i++) {
      programs[i] = compile(CASES[i].pattern);
    }
    if (warm == 1) {
      CHECK_EQ(run_all(programs), 0, "the matchings before the completion");
    }
    snapshot_t snapshots[NUM_CASES];
    for (size_t i = 0; i < NUM_CASES; i++) {
      if (programs[i] == NULL) {
        continue;
      }
      size_t size = nk_program_size(programs[i]);
      bool made = programs[i]->cache == NULL;
      CHECK(nk_program_complete(programs[i]), "/%s/: completed", CASES[i].pattern);
      CHECK(nk_program_stateless(programs[i]), "/%s/: stateless", CASES[i].pattern);
      bool completed = programs[i]->stateless_status == INK_STATELESS_STATUS_COMPLETED;
      if (made && completed && CHECK(programs[i]->cache != NULL, "/%s/: the cache", CASES[i].pattern)) {
        CHECK_EQ(
          nk_program_size(programs[i]),
          size + cache_size(programs[i]->cache),
          "/%s/: the size with the caches",
          CASES[i].pattern
        );
      }
      take_snapshot(programs[i], &snapshots[i]);
    }
    for (int round = 0; round < 3; round++) {
      CHECK_EQ(run_all(programs), 0, "the matchings of the round %d after the completion", round);
    }
    for (size_t i = 0; i < NUM_CASES; i++) {
      if (programs[i] == NULL) {
        continue;
      }
      CHECK(same_as_snapshot(programs[i], &snapshots[i]), "/%s/ on %s: unchanged", CASES[i].pattern, CASES[i].str);
      free_snapshot(&snapshots[i]);
      nk_program_free(programs[i]);
    }
  }
}

static void test_by_the_dfas(const void* arg) {
  (void)arg;
  static const struct {
    const char* pattern;
    const char* str;
    ink_engine_t engine;
    uint32_t used;
  } cases[] = {
    {"(?:a|b)*a(?:a|b){3}", "bbababbb", INK_ENGINE_DFA, 1U << INK_ENGINE_DFA},
    {"ab+c", ABX10 ABX10 ABX10 "abbc", INK_ENGINE_DFA, 1U << INK_ENGINE_DFA},
    {"(**no_backtrack)(a|b)*c", "xababc", INK_ENGINE_AUTO, 1U << INK_ENGINE_DFA | 1U << INK_ENGINE_PIKE},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile(cases[i].pattern);
    if (program == NULL || !CHECK(nk_program_complete(program), "/%s/: completed", cases[i].pattern)) {
      nk_program_free(program);
      continue;
    }
    const uint8_t* str = (const uint8_t*)cases[i].str;
    nk_span_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, cases[i].engine);
    nk_error_t err = ink_match_by_state(
      &state,
      NULL,
      str,
      strlen(cases[i].str),
      (nk_span_t){0, strlen(cases[i].str)},
      false,
      &match,
      &matched
    );
    uint32_t used = ink_match_state_engines_used(&state);
    ink_match_state_destroy(&state);
    CHECK(err == NK_SUCCESS && matched, "/%s/: the match", cases[i].pattern);
    CHECK_EQ(used, cases[i].used, "/%s/: the engines", cases[i].pattern);
    nk_program_free(program);
  }
}

static void test_by_the_dfa_with_no_skips(const void* arg) {
  (void)arg;
  static const struct {
    const char* pattern;
    const char* str;
    size_t begin;
    size_t end;
  } cases[] = {
    {"[A-Za-z]{8,13}", "it is extraordinary", 6, 19},
    {"\\p{L}{3}\\d", "abcde fgh1 xyz", 6, 10},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile(cases[i].pattern);
    if (program == NULL || !CHECK(nk_program_complete(program), "/%s/: completed", cases[i].pattern)) {
      nk_program_free(program);
      continue;
    }
    const uint8_t* str = (const uint8_t*)cases[i].str;
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = false;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    ink_match_state_set_engine(&state, INK_ENGINE_DFA);
    nk_error_t err = ink_match_by_state(
      &state,
      NULL,
      str,
      strlen(cases[i].str),
      (nk_span_t){0, strlen(cases[i].str)},
      false,
      &match,
      &matched
    );
    ink_match_state_destroy(&state);
    CHECK(err == NK_SUCCESS && matched, "/%s/: the match", cases[i].pattern);
    CHECK(
      captures[0].begin == cases[i].begin && captures[0].end == cases[i].end,
      "/%s/: the range of the match: %zu...%zu",
      cases[i].pattern,
      captures[0].begin,
      captures[0].end
    );
    nk_program_free(program);
  }
}

static void test_absences_by_their_dfas(const void* arg) {
  (void)arg;
  static const char* const sources[] = {"\\A.*(?~a.*b)c", "(?<=c(?~b.*a).*\\z)"};
  static const char* const strs[] = {"aaaaaaaaaaaaaaaa", "baaaaaaaaaaaaaaa"};
  for (size_t i = 0; i < 2; i++) {
    nk_program_t* program = compile(sources[i]);
    if (program == NULL || !CHECK(nk_program_complete(program), "/%s/: completed", sources[i])) {
      nk_program_free(program);
      continue;
    }
    const ink_program_cache_t* cache = program->cache;
    CHECK(cache->dfas[INK_DFA_ABSENCE_FORWARD].num_states > 1, "/%s/: the forward DFA of X", sources[i]);
    CHECK(cache->dfas[INK_DFA_ABSENCE_REVERSE].num_states > 1, "/%s/: the reverse DFA of X", sources[i]);
    snapshot_t snapshot;
    take_snapshot(program, &snapshot);
    const uint8_t* str = (const uint8_t*)strs[i];
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = true;
    ink_match_state_t state;
    ink_match_state_init(&state, program, NULL);
    ink_match_state_set_memo_mode(&state, INK_MEMO_ALWAYS);
    nk_error_t err =
      ink_match_by_state(&state, NULL, str, strlen(strs[i]), (nk_span_t){0, strlen(strs[i])}, false, &match, &matched);
    size_t reads = ink_match_state_absence_reads(&state);
    ink_match_state_destroy(&state);
    CHECK(err == NK_SUCCESS && !matched, "/%s/: no match", sources[i]);
    CHECK(reads > 0, "/%s/: read by the DFAs", sources[i]);
    CHECK(same_as_snapshot(program, &snapshot), "/%s/: unchanged", sources[i]);
    free_snapshot(&snapshot);
    nk_program_free(program);
  }
}

static void test_without_caches(const void* arg) {
  (void)arg;
  static const char* const sources[] = {"(a*)\\1b", "\\X"};
  static const stateless_case_t cases[] = {
    {"(a*)\\1b", "xaaaab", 1, 6, false},
    {"\\X", "xy", 0, 1, false},
  };
  for (size_t i = 0; i < 2; i++) {
    nk_program_t* program = compile(sources[i]);
    if (program == NULL) {
      continue;
    }
    CHECK_EQ(program->stateless_status, INK_STATELESS_STATUS_NO_CACHE_NEEDED, "/%s/: no cache needed", sources[i]);
    CHECK(nk_program_stateless(program), "/%s/: stateless", sources[i]);
    for (size_t e = 0; e < NUM_ENGINES; e++) {
      CHECK_EQ(
        run_case(program, &cases[i], ENGINES[e]),
        0,
        "/%s/: the matchings by the engine %d",
        sources[i],
        ENGINES[e]
      );
    }
    CHECK(nk_program_complete(program), "/%s/: completed", sources[i]);
    CHECK_EQ(
      program->stateless_status,
      INK_STATELESS_STATUS_NO_CACHE_NEEDED,
      "/%s/: still no cache needed",
      sources[i]
    );
    CHECK(program->cache == NULL, "/%s/: no cache", sources[i]);
    nk_program_free(program);
  }
}

static void test_stateless_status(const void* arg) {
  (void)arg;
  static const struct {
    const char* source;
    ink_stateless_status_t made;
    bool completed;
    ink_stateless_status_t after;
  } cases[] = {
    {"ab+c", INK_STATELESS_STATUS_NOT_TRIED, true, INK_STATELESS_STATUS_COMPLETED},
    {"(**no_backtrack)(a|b)*c", INK_STATELESS_STATUS_NOT_TRIED, true, INK_STATELESS_STATUS_COMPLETED},
    {"\\A(?~ab)", INK_STATELESS_STATUS_NOT_TRIED, true, INK_STATELESS_STATUS_COMPLETED},
    {"(a*)\\1b", INK_STATELESS_STATUS_NO_CACHE_NEEDED, true, INK_STATELESS_STATUS_NO_CACHE_NEEDED},
    {"\\X", INK_STATELESS_STATUS_NO_CACHE_NEEDED, true, INK_STATELESS_STATUS_NO_CACHE_NEEDED},
    {"(**max_dfa_cache_size=4096)c(?:a|b)*a(?:a|b){12}",
     INK_STATELESS_STATUS_NOT_TRIED,
     false,
     INK_STATELESS_STATUS_TOO_LARGE},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile(cases[i].source);
    if (program == NULL) {
      continue;
    }
    CHECK_EQ(program->stateless_status, cases[i].made, "/%s/: made", cases[i].source);
    CHECK_EQ(nk_program_complete(program), cases[i].completed, "/%s/: completed", cases[i].source);
    CHECK_EQ(program->stateless_status, cases[i].after, "/%s/: after the completion", cases[i].source);
    CHECK_EQ(nk_program_stateless(program), cases[i].completed, "/%s/: stateless", cases[i].source);
    snapshot_t snapshot;
    take_snapshot(program, &snapshot);
    CHECK_EQ(nk_program_complete(program), cases[i].completed, "/%s/: completed again", cases[i].source);
    CHECK(same_as_snapshot(program, &snapshot), "/%s/: unchanged by the completion again", cases[i].source);
    free_snapshot(&snapshot);
    nk_program_free(program);
  }
}

static void test_cache_per_match(const void* arg) {
  (void)arg;
  nk_program_t* programs[NUM_CASES];
  for (size_t i = 0; i < NUM_CASES; i++) {
    programs[i] = compile(CASES[i].pattern);
  }
  CHECK_EQ(run_all(programs), 0, "the matchings with the caches of the programs");
  for (size_t i = 0; i < NUM_CASES; i++) {
    if (programs[i] == NULL) {
      continue;
    }
    ink_program_set_cache_per_match(programs[i]);
    ink_stateless_status_t status = programs[i]->stateless_status;
    CHECK(
      status == INK_STATELESS_STATUS_CACHE_PER_MATCH || status == INK_STATELESS_STATUS_NO_CACHE_NEEDED,
      "/%s/: a cache per match",
      CASES[i].pattern
    );
    CHECK(nk_program_stateless(programs[i]), "/%s/: stateless", CASES[i].pattern);
    CHECK(programs[i]->cache == NULL, "/%s/: no cache before the matchings", CASES[i].pattern);
    CHECK(nk_program_complete(programs[i]), "/%s/: completed", CASES[i].pattern);
    CHECK_EQ(programs[i]->stateless_status, status, "/%s/: unchanged by the completion", CASES[i].pattern);
  }
  CHECK_EQ(run_all(programs), 0, "the matchings with the caches of their own");
  for (size_t i = 0; i < NUM_CASES; i++) {
    if (programs[i] != NULL) {
      CHECK(programs[i]->cache == NULL, "/%s/: no cache after the matchings", CASES[i].pattern);
      nk_program_free(programs[i]);
    }
  }
}

static nk_program_t* compile_fast(const char* source) {
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = SIZE_MAX;
  options.match_options.upgrade_ticks = SIZE_MAX;
  return compile_with(source, options);
}

static void test_fast_compile_status(const void* arg) {
  (void)arg;
  static const struct {
    const char* source;
    ink_stateless_status_t upgraded;
  } cases[] = {
    {"(?:a|b)*a(?:a|b){3}", INK_STATELESS_STATUS_NOT_TRIED},
    {"(a*)\\1b", INK_STATELESS_STATUS_NO_CACHE_NEEDED},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile_fast(cases[i].source);
    if (program == NULL || !CHECK(ink_program_body(program)->fast_compile, "/%s/: a fast compile", cases[i].source)) {
      nk_program_free(program);
      continue;
    }
    CHECK_EQ(program->stateless_status, INK_STATELESS_STATUS_NOT_TRIED, "/%s/: the fast compile", cases[i].source);
    CHECK(!nk_program_stateless(program), "/%s/: not stateless before the upgrade", cases[i].source);
    nk_program_linear_time(program);
    CHECK(!ink_program_body(program)->fast_compile, "/%s/: upgraded", cases[i].source);
    CHECK_EQ(program->stateless_status, cases[i].upgraded, "/%s/: after the upgrade", cases[i].source);
    nk_program_free(program);
  }
}

static void test_fast_compile(const void* arg) {
  (void)arg;
  nk_program_t* programs[NUM_CASES];
  size_t fast = 0;
  for (size_t i = 0; i < NUM_CASES; i++) {
    programs[i] = compile_fast(CASES[i].pattern);
    if (programs[i] != NULL) {
      fast += ink_program_body(programs[i])->fast_compile;
      CHECK(nk_program_complete(programs[i]), "/%s/: completed", CASES[i].pattern);
      CHECK(nk_program_stateless(programs[i]), "/%s/: stateless", CASES[i].pattern);
      CHECK(!ink_program_body(programs[i])->fast_compile, "/%s/: upgraded", CASES[i].pattern);
      CHECK(programs[i]->fast_compile_body == NULL, "/%s/: the fast compile freed", CASES[i].pattern);
    }
  }
  CHECK(fast > 0, "fast compiles");
  CHECK_EQ(run_all(programs), 0, "the matchings after the completion");
  for (size_t i = 0; i < NUM_CASES; i++) {
    nk_program_free(programs[i]);
  }
}

static void test_fast_compile_upgraded(const void* arg) {
  (void)arg;
  nk_program_t* program = compile_fast("(?:a|b)*a(?:a|b){3}");
  if (program == NULL || !CHECK(ink_program_body(program)->fast_compile, "a fast compile")) {
    nk_program_free(program);
    return;
  }
  nk_program_linear_time(program);
  CHECK(program->fast_compile_body != NULL, "upgraded with the fast compile kept");
  CHECK(nk_program_complete(program), "completed");
  CHECK(program->fast_compile_body == NULL, "the fast compile freed");
  nk_program_free(program);
}

static const ink_full_compile_ops_t* full_compile_ops;

static nk_error_t
failing_compile(const void* source, const nk_encoding_t* enc, nk_encoding_cache_t* cache, ink_program_body_t** out) {
  (void)source;
  (void)enc;
  (void)cache;
  *out = NULL;
  return NK_ERR_MEMORY_ALLOCATION_FAILED;
}

static const ink_full_compile_ops_t failing_ops = {
  .compile = failing_compile,
};

static void test_failed_upgrade(const void* arg) {
  (void)arg;
  nk_program_t* program = compile_fast("(?:a|b)*a(?:a|b){3}");
  if (program == NULL || !CHECK(ink_program_body(program)->fast_compile, "a fast compile")) {
    nk_program_free(program);
    return;
  }
  full_compile_ops = program->full_compile_ops;
  program->full_compile_ops = &failing_ops;
  CHECK(!nk_program_complete(program), "not completed");
  CHECK(!nk_program_stateless(program), "not stateless");
  CHECK_EQ(program->stateless_status, INK_STATELESS_STATUS_NOT_TRIED, "tried again");
  CHECK(ink_program_body(program)->fast_compile, "not upgraded");
  CHECK(program->cache == NULL, "no cache");
  program->full_compile_ops = full_compile_ops;
  CHECK(nk_program_complete(program), "completed by the next try");
  CHECK(nk_program_stateless(program), "stateless by the next try");
  nk_program_free(program);
}

#define CTX_END_PREVIOUS_MATCH (UINT32_C(1) << 31)

static uint32_t initial_by_states(const ink_dfa_t* d, uint32_t ctx, uint32_t root) {
  for (size_t i = 1; i < d->num_states; i++) {
    const ink_dfa_state_t* st = &d->states[i];
    if ((st->ctx & d->key_mask) == ctx && st->len == 1 && d->pool[st->at] == root) {
      return (uint32_t)i << d->shift;
    }
  }
  return UINT32_MAX;
}

static void test_initial_states(const void* arg) {
  (void)arg;
  for (size_t i = 0; i < NUM_CASES; i++) {
    nk_program_t* program = compile(CASES[i].pattern);
    if (program == NULL || !CHECK(nk_program_complete(program), "/%s/: completed", CASES[i].pattern)) {
      nk_program_free(program);
      continue;
    }
    for (size_t r = 0; r < INK_DFA_ROLES; r++) {
      if (program->cache == NULL) {
        break;
      }
      const ink_dfa_t* d = &program->cache->dfas[r];
      if (d->num_states <= 1) {
        continue;
      }
      bool matching = (d->key_mask & CTX_END_PREVIOUS_MATCH) != 0;
      size_t contexts = (size_t)d->num_classes + 1;
      CHECK(d->num_initial_roots > 0, "/%s/: the roots of the DFA %zu", CASES[i].pattern, r);
      const uint32_t* rows = d->initial_rows;
      for (size_t k = 0; k < d->num_initial_roots; k++) {
        for (size_t c = 0; c < contexts; c++) {
          for (uint32_t m = 0; m <= (uint32_t)matching; m++) {
            uint32_t ctx =
              (c < d->num_classes ? d->class_bits[c] & d->key_mask : 0) | (m != 0 ? CTX_END_PREVIOUS_MATCH : 0);
            uint32_t row = *rows++;
            CHECK_EQ(
              row,
              initial_by_states(d, ctx, d->initial_roots[k]),
              "/%s/: the DFA %zu from the root %zu after the class %zu",
              CASES[i].pattern,
              r,
              k,
              c
            );
            if (m == 0) {
              CHECK(row != UINT32_MAX, "/%s/: the DFA %zu made from the root %zu", CASES[i].pattern, r, k);
            }
          }
        }
      }
    }
    nk_program_free(program);
  }
}

static void search_once(const nk_program_t* program, const char* source, size_t expected_end) {
  uint8_t str[64];
  memset(str, 'a', sizeof(str));
  str[0] = 'c';
  nk_span_t captures[2];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  ink_match_state_t state;
  ink_match_state_init(&state, program, NULL);
  nk_error_t err =
    ink_match_by_state(&state, NULL, str, sizeof(str), (nk_span_t){0, sizeof(str)}, false, &match, &matched);
  ink_match_state_destroy(&state);
  CHECK(err == NK_SUCCESS && matched && captures[0].end == expected_end, "/%s/: the match", source);
}

static void test_over_the_limits(const void* arg) {
  (void)arg;
  static const struct {
    const char* source;
    size_t end;
  } cases[] = {
    {"(**max_dfa_cache_size=4096)c(?:a|b)*a(?:a|b){12}", 64},
    {"(**max_dfa_cache_size=4096)(**no_backtrack)c((?:a|b)*a)(?:a|b){12}", 64},
    {"(**max_pike_cache_size=40)(**no_backtrack)c((?:a|b)*a)(?:a|b){2}", 64},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_program_t* program = compile(cases[i].source);
    if (program == NULL) {
      continue;
    }
    CHECK(!nk_program_complete(program), "/%s/: not completed", cases[i].source);
    CHECK(!nk_program_stateless(program), "/%s/: not stateless", cases[i].source);
    CHECK_EQ(program->stateless_status, INK_STATELESS_STATUS_TOO_LARGE, "/%s/: not tried again", cases[i].source);
    const ink_program_cache_t* cache = program->cache;
    if (CHECK(cache != NULL, "/%s/: the cache", cases[i].source)) {
      for (size_t r = 0; r < INK_DFA_ROLES; r++) {
        CHECK(cache->dfas[r].bytes <= cache->dfas[r].limit, "/%s/: the DFA %zu within its limit", cases[i].source, r);
        CHECK(!cache->dfas[r].frozen, "/%s/: the DFA %zu not frozen", cases[i].source, r);
      }
      CHECK(cache->classes.bytes <= cache->classes.limit, "/%s/: the Pike VM within its limit", cases[i].source);
      CHECK(!cache->classes.frozen, "/%s/: the Pike VM not frozen", cases[i].source);
    }
    search_once(program, cases[i].source, cases[i].end);
    snapshot_t snapshot;
    take_snapshot(program, &snapshot);
    CHECK(!nk_program_complete(program), "/%s/: not completed again", cases[i].source);
    CHECK(same_as_snapshot(program, &snapshot), "/%s/: not tried again", cases[i].source);
    free_snapshot(&snapshot);
    search_once(program, cases[i].source, cases[i].end);
    nk_program_free(program);
  }
}

#define THREADS 4
#define ROUNDS 20

typedef struct {
  nk_program_t* const* programs;
  const stateless_case_t* cases;
  size_t num_cases;
  bool release;
  size_t wrong;
} worker_t;

static void* run_worker(void* arg) {
  worker_t* w = (worker_t*)arg;
  for (size_t round = 0; round < ROUNDS; round++) {
    w->wrong += run_cases(w->programs, w->cases, w->num_cases);
    for (size_t i = 0; w->release && i < w->num_cases; i++) {
      if (w->programs[i] != NULL) {
        nk_program_release_fast_compile(w->programs[i]);
      }
    }
  }
  return NULL;
}

static void
run_in_threads(nk_program_t* const* programs, const stateless_case_t* cases, size_t num_cases, bool release) {
  worker_t workers[THREADS];
  pthread_t threads[THREADS];
  bool started[THREADS];
  for (size_t t = 0; t < THREADS; t++) {
    workers[t] = (worker_t){.programs = programs, .cases = cases, .num_cases = num_cases, .release = release};
    started[t] = pthread_create(&threads[t], NULL, run_worker, &workers[t]) == 0;
    CHECK(started[t], "the thread %zu", t);
  }
  for (size_t t = 0; t < THREADS; t++) {
    if (started[t]) {
      pthread_join(threads[t], NULL);
      CHECK_EQ(workers[t].wrong, 0, "the wrong matches of the thread %zu", t);
    }
  }
}

static void test_threads(const void* arg) {
  (void)arg;
  nk_program_t* programs[NUM_CASES];
  snapshot_t snapshots[NUM_CASES];
  for (size_t i = 0; i < NUM_CASES; i++) {
    programs[i] = compile(CASES[i].pattern);
    if (programs[i] != NULL) {
      CHECK(nk_program_complete(programs[i]), "/%s/: completed", CASES[i].pattern);
      take_snapshot(programs[i], &snapshots[i]);
    }
  }
  run_in_threads(programs, CASES, NUM_CASES, false);
  for (size_t i = 0; i < NUM_CASES; i++) {
    if (programs[i] != NULL) {
      CHECK(same_as_snapshot(programs[i], &snapshots[i]), "/%s/: unchanged", CASES[i].pattern);
      free_snapshot(&snapshots[i]);
      nk_program_free(programs[i]);
    }
  }
}

static const stateless_case_t LITERAL_CASES[] = {
  {"a", "xxax", 2, 3, false},
  {"a", "xxax", 2, 3, true},
  {"abc", "xabcx", 1, 4, false},
  {"[a-c]", "xxbx", 2, 3, false},
  {"[a-c]+", "xabcx", 1, 4, false},
  {"[a-c]+", "xabcx", 1, 4, true},
  {"[a-c]+", "xyz", NONE, NONE, false},
  {"\\d+", "ab123", 2, 5, false},
  {"(?i)[a-c]+", "xAbCx", 1, 4, false},
};

#define NUM_LITERAL_CASES (sizeof(LITERAL_CASES) / sizeof(LITERAL_CASES[0]))

// Their fast compiles, which would upgrade on any string or tick, are stateless with no completion.
static void test_literals_in_threads(const void* arg) {
  (void)arg;
  nk_pattern_options_t options = nk_pattern_options_default();
  options.match_options.upgrade_len = 1;
  options.match_options.upgrade_ticks = 1;
  nk_program_t* programs[NUM_LITERAL_CASES];
  snapshot_t snapshots[NUM_LITERAL_CASES];
  for (size_t i = 0; i < NUM_LITERAL_CASES; i++) {
    programs[i] = compile_with(LITERAL_CASES[i].pattern, options);
    if (programs[i] != NULL) {
      CHECK(
        ink_program_body(programs[i])->search_method == INK_SEARCH_LITERAL && nk_program_stateless(programs[i]),
        "/%s/: a stateless literal",
        LITERAL_CASES[i].pattern
      );
      take_snapshot(programs[i], &snapshots[i]);
    }
  }
  run_in_threads(programs, LITERAL_CASES, NUM_LITERAL_CASES, true);
  for (size_t i = 0; i < NUM_LITERAL_CASES; i++) {
    if (programs[i] != NULL) {
      CHECK(same_as_snapshot(programs[i], &snapshots[i]), "/%s/: unchanged", LITERAL_CASES[i].pattern);
      free_snapshot(&snapshots[i]);
      nk_program_free(programs[i]);
    }
  }
}

void engine_stateless_register(test_add_fn_t add) {
  add("engine_stateless/matchings_write_nothing", test_matchings_write_nothing, NULL);
  add("engine_stateless/by_the_dfas", test_by_the_dfas, NULL);
  add("engine_stateless/by_the_dfa_with_no_skips", test_by_the_dfa_with_no_skips, NULL);
  add("engine_stateless/absences_by_their_dfas", test_absences_by_their_dfas, NULL);
  add("engine_stateless/without_caches", test_without_caches, NULL);
  add("engine_stateless/stateless_status", test_stateless_status, NULL);
  add("engine_stateless/fast_compile_status", test_fast_compile_status, NULL);
  add("engine_stateless/cache_per_match", test_cache_per_match, NULL);
  add("engine_stateless/fast_compile", test_fast_compile, NULL);
  add("engine_stateless/fast_compile_upgraded", test_fast_compile_upgraded, NULL);
  add("engine_stateless/failed_upgrade", test_failed_upgrade, NULL);
  add("engine_stateless/initial_states", test_initial_states, NULL);
  add("engine_stateless/over_the_limits", test_over_the_limits, NULL);
  add("engine_stateless/threads", test_threads, NULL);
  add("engine_stateless/literals_in_threads", test_literals_in_threads, NULL);
}
