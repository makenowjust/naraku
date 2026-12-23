#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/error.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/interrupt.h>
#include <naraku/internal/engine/memo.h>
#include <naraku/internal/engine/state.h>

#include <stdio.h>
#include <string.h>

static nk_program_t* compile(const char* source) {
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    return NULL;
  }
  const uint8_t* bytes = (const uint8_t*)source;
  nk_pattern_t* pattern = NULL;
  nk_program_t* prog = NULL;
  nk_error_t err = nk_pattern_new(
    bytes,
    strlen(source),
    &nk_encoding_utf_8,
    nk_pattern_options_default(),
    cache,
    NULL,
    &pattern,
    &prog
  );
  if (CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source)) {
    if (prog == NULL) {
      err = nk_program_new(pattern, &nk_encoding_utf_8, cache, NULL, &prog);
    }
    CHECK(err == NK_SUCCESS && prog != NULL, "the program of %s", source);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
  return prog;
}

static size_t check_match_at(ink_match_state_t* state, const uint8_t* str, size_t len) {
  nk_span_t captures[2];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  ink_match_state_set_engine(state, INK_ENGINE_BACKTRACK);
  ink_match_state_set_memo_mode(state, INK_MEMO_ALWAYS);
  nk_error_t err = cache == NULL
                     ? NK_ERR_MEMORY_ALLOCATION_FAILED
                     : ink_match_by_state(state, cache, str, len, (nk_span_t){0, 0}, false, &match, &matched);
  nk_encoding_cache_free(cache);
  CHECK_EQ(err, NK_SUCCESS, "%zu bytes: the error", len);
  if (CHECK(matched, "%zu bytes: a match", len)) {
    CHECK_EQ(captures[0].begin, 0, "%zu bytes: the beginning", len);
    CHECK_EQ(captures[0].end, len, "%zu bytes: the end", len);
  }
  return ink_match_state_memo_visits(state);
}

static void test_stack_freed_when_the_memo_table_stops(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("(**max_match_stack_size=16384)(**memo_table=evict)\\A(a)(?>[ab]*)c\\1");
  if (prog == NULL) {
    return;
  }
  enum { LONG_LEN = 1002, SHORT_LEN = 12 };
  uint8_t str[LONG_LEN];
  memset(str, 'a', LONG_LEN);
  str[LONG_LEN - 2] = 'c';
  ink_match_state_t short_state;
  ink_match_state_init(&short_state, prog, NULL);
  CHECK(check_match_at(&short_state, str + LONG_LEN - SHORT_LEN, SHORT_LEN) > 0, "the visits of the short string");
  const ink_match_state_t* st = &short_state;
  CHECK(st->extra != NULL && st->extra->memo.stack != NULL, "the stack of the waiting keys without a stop");
  ink_match_state_destroy(&short_state);
  ink_match_state_t state;
  ink_match_state_init(&state, prog, NULL);
  CHECK(check_match_at(&state, str, LONG_LEN) > 0, "the visits of the long string");
  st = &state;
  if (CHECK(st->extra != NULL, "the memo table of the long string")) {
    CHECK(st->extra->memo.stack == NULL, "the stack of the waiting keys after the stop");
    CHECK_EQ(st->extra->memo.stack_cap, 0, "the capacity of the stack after the stop");
  }
  ink_match_state_destroy(&state);
  nk_program_free(prog);
}

typedef struct {
  nk_error_t err;
  bool matched;
  nk_span_t captures[2];
  size_t visits;
  size_t retry_after;
  bool given_up;
} match_result_t;

static match_result_t match_with(
  const nk_program_t* prog,
  ink_memo_mode_t mode,
  const nk_match_settings_t* settings,
  const uint8_t* str,
  size_t len
) {
  match_result_t got = {.matched = false};
  nk_match_t match = {.captures = got.captures, .tried_at = 0};
  ink_match_state_t state;
  ink_match_state_init(&state, prog, settings);
  ink_match_state_set_engine(&state, INK_ENGINE_BACKTRACK);
  ink_match_state_set_memo_mode(&state, mode);
  got.err = ink_match_by_state(&state, NULL, str, len, (nk_span_t){0, len}, false, &match, &got.matched);
  got.visits = ink_match_state_memo_visits(&state);
  got.given_up = state.extra != NULL && state.extra->memo.given_up;
  got.retry_after = state.extra != NULL ? state.extra->memo.retry_after : 0;
  ink_match_state_destroy(&state);
  return got;
}

static match_result_t match_by(const nk_program_t* prog, ink_memo_mode_t mode, const uint8_t* str, size_t len) {
  match_result_t got = match_with(prog, mode, NULL, str, len);
  CHECK_EQ(got.err, NK_SUCCESS, "the error");
  return got;
}

static size_t give_ups(const match_result_t* got) {
  size_t n = 0;
  for (size_t after = got->retry_after; after >= INK_MEMO_GIVE_UP_VISITS; after /= 2) {
    n++;
  }
  return n;
}

typedef struct {
  const char* source;
  const char* head;
  size_t times;
  const char* tail;
  // The beginning of the match and of the group 1, or `NK_UNSET` for no match.
  size_t begin;
  size_t end;
  size_t group_begin;
  size_t group_end;
} memo_give_up_case_t;

static size_t repeat_string(uint8_t* buf, const memo_give_up_case_t* c) {
  size_t head = strlen(c->head);
  size_t len = 0;
  for (size_t i = 0; i < c->times; i++) {
    memcpy(buf + len, c->head, head);
    len += head;
  }
  memcpy(buf + len, c->tail, strlen(c->tail));
  return len + strlen(c->tail);
}

static void check_match_result(const match_result_t* got, const memo_give_up_case_t* c, const char* how) {
  if (c->begin == NK_UNSET) {
    CHECK(!got->matched, "%s, %zu times, %s: no match", c->source, c->times, how);
    return;
  }
  if (CHECK(got->matched, "%s, %zu times, %s: a match", c->source, c->times, how)) {
    CHECK_EQ(got->captures[0].begin, c->begin, "%s, %zu times, %s: the beginning", c->source, c->times, how);
    CHECK_EQ(got->captures[0].end, c->end, "%s, %zu times, %s: the end", c->source, c->times, how);
    CHECK_EQ(
      got->captures[1].begin,
      c->group_begin,
      "%s, %zu times, %s: the beginning of the group",
      c->source,
      c->times,
      how
    );
    CHECK_EQ(got->captures[1].end, c->group_end, "%s, %zu times, %s: the end of the group", c->source, c->times, how);
  }
}

// Returns the times the matching with `INK_MEMO_AUTO` gave up the memo table.
static size_t check_give_up(const memo_give_up_case_t* c, bool gives_up, bool other_modes) {
  enum { MAX_LEN = 16384 };
  uint8_t str[MAX_LEN];
  size_t len = repeat_string(str, c);
  char evict[128];
  snprintf(evict, sizeof(evict), "(**memo_table=evict)%s", c->source);
  nk_program_t* prog = compile(c->source);
  nk_program_t* evicting = compile(evict);
  if (prog == NULL || evicting == NULL) {
    nk_program_free(prog);
    nk_program_free(evicting);
    return 0;
  }
  match_result_t got;
  if (gives_up) {
    got = match_by(prog, INK_MEMO_NEVER, str, len);
    check_match_result(&got, c, "never");
  }
  got = match_by(prog, INK_MEMO_AUTO, str, len);
  check_match_result(&got, c, "auto");
  size_t times = give_ups(&got);
  if (gives_up) {
    CHECK(times > 0, "%s, %zu times: given up", c->source, c->times);
    // No visit hits, so each try of the memo table ends at the first interrupt point after the check.
    size_t tries = got.given_up ? times : times + 1;
    CHECK(
      got.visits >= times * INK_MEMO_GIVE_UP_VISITS &&
        got.visits <= tries * (INK_MEMO_GIVE_UP_VISITS + INK_INTERRUPT_POINT_TICKS),
      "%s, %zu times: the visits of the tries (%zu)",
      c->source,
      c->times,
      got.visits
    );
  } else {
    CHECK_EQ(times, 0, "%s, %zu times: not given up", c->source, c->times);
    CHECK(got.visits > INK_MEMO_GIVE_UP_VISITS, "%s: the visits beyond the check (%zu)", c->source, got.visits);
  }
  if (!other_modes) {
    nk_program_free(prog);
    nk_program_free(evicting);
    return times;
  }
  got = match_by(prog, INK_MEMO_ALWAYS, str, len);
  check_match_result(&got, c, "always");
  CHECK_EQ(give_ups(&got), 0, "%s, %zu times: not given up when always", c->source, c->times);
  got = match_by(evicting, INK_MEMO_AUTO, str, len);
  check_match_result(&got, c, "evict");
  CHECK_EQ(give_ups(&got), 0, "%s, %zu times: not given up when evict", c->source, c->times);
  CHECK(got.visits > INK_MEMO_GIVE_UP_VISITS, "%s: the visits when evict (%zu)", c->source, got.visits);
  nk_program_free(prog);
  nk_program_free(evicting);
  return times;
}

static void test_memo_given_up_without_hits(const void* arg) {
  (void)arg;
  // The plain backtracking visits the keys quadratically many times in the
  // length, so doubling it adds at most 2 give-ups, whose gaps double.
  const size_t lengths[] = {1000, 2000, 4000};
  enum { LENGTHS = sizeof(lengths) / sizeof(lengths[0]) };
  for (size_t i = 0; i < 3; i++) {
    size_t times[LENGTHS];
    for (size_t j = 0; j < LENGTHS; j++) {
      size_t n = lengths[j];
      const memo_give_up_case_t cases[] = {
        {"(?=(a+))a*b\\1", "a", n, "b", NK_UNSET, 0, 0, 0},
        {"(a+)b\\1", "a", n, "b", NK_UNSET, 0, 0, 0},
        {"(\\w+)\\s+\\1", "a", n, " b b", n + 1, n + 4, n + 1, n + 2},
      };
      times[j] = check_give_up(&cases[i], true, j == 0);
      if (j > 0) {
        CHECK(
          times[j] <= times[j - 1] + 2,
          "%s: the give-ups at %zu times (%zu) and at %zu times (%zu)",
          cases[i].source,
          lengths[j - 1],
          times[j - 1],
          n,
          times[j]
        );
      }
    }
  }
}

static void test_memo_kept_with_hits(const void* arg) {
  (void)arg;
  const memo_give_up_case_t cases[] = {
    {"(a|b)*\\1", "ab", 4000, "c", NK_UNSET, 0, 0, 0},
    {"^(a+)+\\1$", "a", 200, "b", NK_UNSET, 0, 0, 0},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    check_give_up(&cases[i], false, true);
  }
}

typedef struct {
  size_t after;
  size_t calls;
} interrupt_t;

static bool interrupt_after(void* user_data) {
  interrupt_t* interrupt = (interrupt_t*)user_data;
  return ++interrupt->calls > interrupt->after;
}

static void test_memo_retried_with_late_hits(const void* arg) {
  (void)arg;
  // Without the memo table, `(?:x|xx)*` backtracks a number of times
  // exponential in the x's before the z.
  enum { AS = 1000, XS = 64, MAX_INTERRUPT_POINTS = 64, MAX_VISITS = 8 * INK_MEMO_GIVE_UP_VISITS };
  const char* source = "(\\w+)\\s+\\1(?:x|xx)*$";
  uint8_t str[AS + 4 + XS + 1];
  memset(str, 'a', AS);
  memcpy(str + AS, " b b", 4);
  memset(str + AS + 4, 'x', XS);
  str[AS + 4 + XS] = 'z';
  nk_program_t* prog = compile(source);
  if (prog == NULL) {
    return;
  }
  interrupt_t interrupt = {.after = MAX_INTERRUPT_POINTS, .calls = 0};
  nk_match_settings_t settings = {.interrupt_check = interrupt_after, .interrupt_data = &interrupt};
  match_result_t got = match_with(prog, INK_MEMO_AUTO, &settings, str, sizeof(str));
  CHECK_EQ(got.err, NK_SUCCESS, "%s: the error (%zu interrupt points)", source, interrupt.calls);
  CHECK(!got.matched, "%s: no match", source);
  CHECK(give_ups(&got) > 0, "%s: given up", source);
  CHECK(got.visits <= MAX_VISITS, "%s: the visits (%zu)", source, got.visits);
  nk_program_free(prog);
}

static void test_memo_given_up_when_full(const void* arg) {
  (void)arg;
  const char* sources[] = {
    "(**max_memo_table_size=4096)^(a+)+\\1$",
    "(**max_memo_table_size=4096)(**memo_table=evict)^(a+)+\\1$",
  };
  uint8_t str[17];
  memset(str, 'a', 16);
  str[16] = 'b';
  for (size_t i = 0; i < 2; i++) {
    nk_program_t* prog = compile(sources[i]);
    if (prog == NULL) {
      continue;
    }
    match_result_t got = match_by(prog, INK_MEMO_AUTO, str, sizeof(str));
    CHECK(!got.matched, "%s: no match", sources[i]);
    CHECK(got.visits > 0, "%s: the visits", sources[i]);
    CHECK_EQ(give_ups(&got) > 0, i == 0, "%s: given up", sources[i]);
    nk_program_free(prog);
  }
}

void engine_memo_register(test_add_fn_t add) {
  add("engine_memo/stack_freed_when_the_memo_table_stops", test_stack_freed_when_the_memo_table_stops, NULL);
  add("engine_memo/memo_given_up_without_hits", test_memo_given_up_without_hits, NULL);
  add("engine_memo/memo_kept_with_hits", test_memo_kept_with_hits, NULL);
  add("engine_memo/memo_given_up_when_full", test_memo_given_up_when_full, NULL);
  add("engine_memo/memo_retried_with_late_hits", test_memo_retried_with_late_hits, NULL);
}
