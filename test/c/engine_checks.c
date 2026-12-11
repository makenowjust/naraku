#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/error.h>
#include <naraku/internal/engine.h>

#include <stdlib.h>
#include <string.h>

typedef struct {
  uint64_t now;
  uint64_t step;
  size_t calls;
} fake_clock_t;

static uint64_t fake_clock(void* user_data) {
  fake_clock_t* clock = (fake_clock_t*)user_data;
  clock->calls++;
  uint64_t now = clock->now;
  clock->now += clock->step;
  return now;
}

typedef struct {
  size_t after;
  size_t calls;
} interrupt_t;

static bool interrupt_after(void* user_data) {
  interrupt_t* interrupt = (interrupt_t*)user_data;
  return ++interrupt->calls > interrupt->after;
}

static uint32_t opcode(const char* name) {
  for (size_t op = 0; op < ink_insn_count(); op++) {
    if (strcmp(ink_insn_name(op), name) == 0) {
      return (uint32_t)op;
    }
  }
  CHECK(false, "no opcode %s", name);
  return 0;
}

typedef enum {
  PROGRAM_JUMP_LOOP,
  PROGRAM_BACKTRACK_LOOP,
  PROGRAM_MATCH,
} program_kind_t;

static nk_program_t* new_program(program_kind_t kind, const nk_match_limits_t* limits) {
  ink_insn_t insns[2];
  memset(insns, 0, sizeof(insns));
  size_t num_insns = 1;
  switch (kind) {
    case PROGRAM_JUMP_LOOP:
      insns[0].words[0] = opcode("jump");
      break;
    case PROGRAM_BACKTRACK_LOOP:
      insns[0].words[0] = opcode("push");
      insns[1].words[0] = opcode("fail");
      num_insns = 2;
      break;
    case PROGRAM_MATCH:
      insns[0].words[0] = opcode("match");
      break;
  }
  ink_program_desc_t desc = {.insns = insns, .num_insns = num_insns, .match_limits = limits};
  nk_program_t* prog = NULL;
  nk_error_t err = ink_program_new(&nk_encoding_utf_8, &desc, &prog);
  CHECK_EQ(err, NK_SUCCESS, "ink_program_new of the program %d", (int)kind);
  return prog;
}

static nk_match_limits_t limits_with_timeout(uint64_t timeout_ns) {
  nk_match_limits_t limits = nk_match_limits_default();
  limits.match_timeout_ns = timeout_ns;
  return limits;
}

static const uint8_t STRING[] = "abc";

static nk_error_t run(const nk_program_t* prog, nk_matching_state_t* state, bool match_at, bool* matched) {
  size_t captures[2];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  *matched = false;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_error_t err = cache == NULL ? NK_ERR_MEMORY_ALLOCATION_FAILED
                   : match_at    ? nk_match_at(prog, state, cache, STRING, 3, 0, &match, matched)
                                 : nk_search(prog, state, cache, STRING, 3, 0, &match, matched);
  nk_encoding_cache_free(cache);
  return err;
}

static nk_matching_state_t* new_state(void) {
  nk_matching_state_t* state = NULL;
  CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
  return state;
}

static void test_timeout(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  for (int kind = PROGRAM_JUMP_LOOP; kind <= PROGRAM_BACKTRACK_LOOP; kind++) {
    nk_program_t* prog = new_program((program_kind_t)kind, &limits);
    nk_matching_state_t* state = new_state();
    fake_clock_t clock = {.now = 1000, .step = 1, .calls = 0};
    nk_matching_state_set_clock(state, fake_clock, &clock);
    for (int match_at = 0; match_at < 2; match_at++) {
      for (int again = 0; again < 2; again++) {
        clock.calls = 0;
        bool matched;
        nk_error_t err = run(prog, state, match_at != 0, &matched);
        CHECK_EQ(err, NK_ERR_MATCH_TIMEOUT, "program %d, match_at %d, again %d", kind, match_at, again);
        CHECK(!matched, "program %d: not a match", kind);
        CHECK_EQ(clock.calls, 7, "program %d, match_at %d, again %d: the calls of the clock", kind, match_at, again);
      }
    }
    nk_matching_state_free(state);
    nk_program_free(prog);
  }
}

static void test_interrupt(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(1000);
  for (int kind = PROGRAM_JUMP_LOOP; kind <= PROGRAM_BACKTRACK_LOOP; kind++) {
    nk_program_t* prog = new_program((program_kind_t)kind, &limits);
    nk_matching_state_t* state = new_state();
    fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
    for (int with_clock = 0; with_clock < 2; with_clock++) {
      nk_matching_state_set_clock(state, with_clock != 0 ? fake_clock : NULL, &clock);
      for (int match_at = 0; match_at < 2; match_at++) {
        interrupt_t interrupt = {.after = 3, .calls = 0};
        nk_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
        clock.calls = 0;
        bool matched;
        nk_error_t err = run(prog, state, match_at != 0, &matched);
        CHECK_EQ(err, NK_ERR_MATCH_INTERRUPTED, "program %d, clock %d, match_at %d", kind, with_clock, match_at);
        CHECK(!matched, "program %d: not a match", kind);
        CHECK_EQ(interrupt.calls, 4, "program %d: the calls of the interrupt check", kind);
        CHECK_EQ(clock.calls, with_clock != 0 ? 3 : 0, "program %d: the calls of the clock", kind);
      }
    }
    nk_matching_state_free(state);
    nk_program_free(prog);
  }
}

static void test_no_timeout(const void* arg) {
  (void)arg;
  for (int with_clock = 0; with_clock < 2; with_clock++) {
    nk_match_limits_t limits = limits_with_timeout(with_clock != 0 ? 0 : 5);
    nk_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
    nk_matching_state_t* state = new_state();
    fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
    if (with_clock != 0) {
      nk_matching_state_set_clock(state, fake_clock, &clock);
    }
    interrupt_t interrupt = {.after = 100, .calls = 0};
    nk_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
    bool matched;
    CHECK_EQ(run(prog, state, false, &matched), NK_ERR_MATCH_INTERRUPTED, "clock %d", with_clock);
    CHECK_EQ(interrupt.calls, 101, "clock %d: the calls of the interrupt check", with_clock);
    CHECK_EQ(clock.calls, 0, "clock %d: the calls of the clock", with_clock);
    nk_matching_state_free(state);
    nk_program_free(prog);
  }
}

static void test_quick_matching(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(1);
  nk_program_t* prog = new_program(PROGRAM_MATCH, &limits);
  nk_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = 0, .step = 1000, .calls = 0};
  nk_matching_state_set_clock(state, fake_clock, &clock);
  interrupt_t interrupt = {.after = 0, .calls = 0};
  nk_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
  for (int match_at = 0; match_at < 2; match_at++) {
    bool matched;
    CHECK_EQ(run(prog, state, match_at != 0, &matched), NK_SUCCESS, "match_at %d", match_at);
    CHECK(matched, "match_at %d: a match", match_at);
  }
  CHECK_EQ(clock.calls, 0, "the calls of the clock");
  CHECK_EQ(interrupt.calls, 0, "the calls of the interrupt check");
  nk_matching_state_free(state);
  nk_program_free(prog);
}

static void test_limits_of_the_state(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  nk_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
  CHECK_EQ(nk_program_match_limits(prog)->match_timeout_ns, 5, "the timeout of the program");
  nk_program_t* plain = new_program(PROGRAM_MATCH, NULL);
  CHECK_EQ(nk_program_match_limits(plain)->match_timeout_ns, NK_DEFAULT_MATCH_TIMEOUT_NS, "the default timeout");
  CHECK_EQ(nk_program_match_limits(plain)->max_match_stack_size, NK_DEFAULT_MAX_MATCH_STACK_SIZE, "the default");
  nk_program_free(plain);
  nk_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
  nk_matching_state_set_clock(state, fake_clock, &clock);
  nk_match_limits_t own = limits_with_timeout(50);
  const struct {
    const nk_match_limits_t* limits;
    size_t calls;
  } cases[] = {{NULL, 7}, {&own, 52}, {NULL, 7}};
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_matching_state_set_match_limits(state, cases[i].limits);
    clock.calls = 0;
    bool matched;
    CHECK_EQ(run(prog, state, false, &matched), NK_ERR_MATCH_TIMEOUT, "case %zu", i);
    CHECK_EQ(clock.calls, cases[i].calls, "case %zu: the calls of the clock", i);
  }
  nk_matching_state_free(state);
  nk_program_free(prog);
}

static void test_state_after_a_stop(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  nk_program_t* loop = new_program(PROGRAM_BACKTRACK_LOOP, &limits);
  nk_program_t* match = new_program(PROGRAM_MATCH, &limits);
  nk_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
  nk_matching_state_set_clock(state, fake_clock, &clock);
  for (int memo_mode = INK_MEMO_AUTO; memo_mode <= INK_MEMO_NEVER; memo_mode++) {
    ink_matching_state_set_memo_mode(state, (ink_memo_mode_t)memo_mode);
    bool matched;
    CHECK_EQ(run(loop, state, false, &matched), NK_ERR_MATCH_TIMEOUT, "memo mode %d", memo_mode);
    CHECK_EQ(run(match, state, false, &matched), NK_SUCCESS, "memo mode %d: after the stop", memo_mode);
    CHECK(matched, "memo mode %d: a match after the stop", memo_mode);
  }
  nk_matching_state_free(state);
  nk_program_free(match);
  nk_program_free(loop);
}

static void test_deadline_at_the_end_of_time(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(UINT64_MAX);
  nk_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
  nk_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = UINT64_MAX - 1000, .step = 1, .calls = 0};
  nk_matching_state_set_clock(state, fake_clock, &clock);
  interrupt_t interrupt = {.after = 100, .calls = 0};
  nk_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
  bool matched;
  CHECK_EQ(run(prog, state, false, &matched), NK_ERR_MATCH_INTERRUPTED, "the interrupt check stops it");
  CHECK_EQ(clock.calls, 100, "the calls of the clock");
  nk_matching_state_free(state);
  nk_program_free(prog);
}

static nk_program_t* compile(const char* source) {
  nk_encoding_cache_t* encoding_cache = nk_encoding_cache_new();
  if (!CHECK(encoding_cache != NULL, "the encoding cache")) {
    return NULL;
  }
  const uint8_t* bytes = (const uint8_t*)source;
  nk_pattern_t* pattern = NULL;
  nk_program_t* prog = NULL;
  nk_error_t err = nk_pattern_new(
    bytes,
    bytes + strlen(source),
    &nk_encoding_utf_8,
    nk_pattern_options_default(),
    encoding_cache,
    NULL,
    &pattern,
    &prog
  );
  if (CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source)) {
    CHECK(prog != NULL, "the program of %s", source);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(encoding_cache);
  return prog;
}

#define UNWRITTEN ((size_t)0x5a5a5a5a)

typedef enum {
  STOP_BY_TIMEOUT,
  STOP_BY_INTERRUPT,
  NO_STOP,
} stop_t;

// After the match of `a`, the Pike VM and the DFA go on for one of `[a-z]*\d`,
// which comes first, through the long string.
static void test_no_match_at_a_stop(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("\\A(?:[a-z]*\\d|a)");
  if (prog == NULL) {
    return;
  }
  CHECK_EQ(nk_program_num_captures(prog), 0, "no groups");
  const ink_program_body_t* full;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (!CHECK(cache != NULL, "the encoding cache")) {
    nk_program_free(prog);
    return;
  }
  CHECK_EQ(ink_program_upgrade(prog, cache, &full, NULL), NK_SUCCESS, "the upgrade");
  CHECK(ink_program_has_nfa(full), "an NFA, for the Pike VM");
  CHECK(ink_program_has_dfa(full), "a DFA");
  size_t len = 1 + ((size_t)1 << 20);
  uint8_t* str = (uint8_t*)malloc(len);
  if (!CHECK(str != NULL, "the string")) {
    nk_encoding_cache_free(cache);
    nk_program_free(prog);
    return;
  }
  str[0] = 'a';
  memset(str + 1, 'b', len - 1);
  static const ink_engine_t engines[] = {INK_ENGINE_BACKTRACK, INK_ENGINE_PIKE, INK_ENGINE_DFA};
  nk_match_limits_t limits = limits_with_timeout(1);
  nk_matching_state_t* state = new_state();
  for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
    ink_matching_state_set_engine(state, engines[e]);
    for (int match_at = 0; match_at < 2; match_at++) {
      for (int stop = STOP_BY_TIMEOUT; stop <= NO_STOP; stop++) {
        fake_clock_t clock = {.now = 0, .step = 1000000, .calls = 0};
        interrupt_t interrupt = {.after = 1, .calls = 0};
        nk_matching_state_set_clock(state, stop == STOP_BY_TIMEOUT ? fake_clock : NULL, &clock);
        nk_matching_state_set_interrupt_check(state, stop == STOP_BY_INTERRUPT ? interrupt_after : NULL, &interrupt);
        nk_matching_state_set_match_limits(state, stop == NO_STOP ? NULL : &limits);
        size_t captures[2] = {UNWRITTEN, UNWRITTEN};
        nk_match_t match = {.captures = captures, .tried_at = UNWRITTEN};
        bool matched = true;
        nk_error_t err = match_at != 0 ? nk_match_at(prog, state, cache, str, len, 0, &match, &matched)
                                       : nk_search(prog, state, cache, str, len, 0, &match, &matched);
        const char* name = stop == STOP_BY_TIMEOUT ? "timeout" : stop == STOP_BY_INTERRUPT ? "interrupt" : "no stop";
        CHECK_EQ(
          ink_matching_state_engines_used(state),
          UINT32_C(1) << engines[e],
          "engine %d, match_at %d, %s: the engine that ran",
          (int)engines[e],
          match_at,
          name
        );
        if (stop == NO_STOP) {
          CHECK_EQ(err, NK_SUCCESS, "engine %d, match_at %d", (int)engines[e], match_at);
          CHECK(matched, "engine %d, match_at %d: a match", (int)engines[e], match_at);
          CHECK(
            captures[0] == 0 && captures[1] == 1 && match.tried_at == 0,
            "engine %d, match_at %d: the match of `a`",
            (int)engines[e],
            match_at
          );
          continue;
        }
        CHECK_EQ(
          err,
          stop == STOP_BY_TIMEOUT ? NK_ERR_MATCH_TIMEOUT : NK_ERR_MATCH_INTERRUPTED,
          "engine %d, match_at %d, %s",
          (int)engines[e],
          match_at,
          name
        );
        CHECK_EQ(
          clock.calls,
          stop == STOP_BY_TIMEOUT ? 2 : 0,
          "engine %d, match_at %d, %s",
          (int)engines[e],
          match_at,
          name
        );
        CHECK_EQ(
          interrupt.calls,
          stop == STOP_BY_INTERRUPT ? 2 : 0,
          "engine %d, match_at %d, %s",
          (int)engines[e],
          match_at,
          name
        );
        CHECK(!matched, "engine %d, match_at %d, %s: not a match", (int)engines[e], match_at, name);
        CHECK(
          captures[0] == UNWRITTEN && captures[1] == UNWRITTEN && match.tried_at == UNWRITTEN,
          "engine %d, match_at %d, %s: the match is not written (%zu, %zu, tried at %zu)",
          (int)engines[e],
          match_at,
          name,
          captures[0],
          captures[1],
          match.tried_at
        );
      }
    }
  }
  nk_matching_state_free(state);
  free(str);
  nk_program_free(prog);
  nk_encoding_cache_free(cache);
}

// The positions that the prefilter passes over take ticks, so the checks run
// once for each `INK_CHECK_TICKS` of them.
static void test_checks_while_the_prefilter_passes_over(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("xy\\d");
  if (prog == NULL) {
    return;
  }
  size_t len = (size_t)1 << 20;
  uint8_t* str = (uint8_t*)malloc(len);
  nk_matching_state_t* state = new_state();
  if (CHECK(str != NULL, "the string") && state != NULL) {
    memset(str, 'z', len);
    for (size_t at = 0; at < len; at += (size_t)1 << 16) {
      str[at + ((size_t)1 << 16) - 2] = 'x';
      str[at + ((size_t)1 << 16) - 1] = 'y';
    }
    ink_matching_state_set_engine(state, INK_ENGINE_BACKTRACK);
    interrupt_t interrupt = {.after = SIZE_MAX, .calls = 0};
    nk_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
    nk_encoding_cache_t* cache = nk_encoding_cache_new();
    size_t captures[2];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = true;
    if (CHECK(cache != NULL, "the encoding cache")) {
      CHECK_EQ(nk_search(prog, state, cache, str, len, 0, &match, &matched), NK_SUCCESS, "nk_search");
      CHECK(!matched, "no match");
      CHECK_EQ(interrupt.calls, 64, "the calls of the interrupt check, one for each 2^14 bytes");
    }
    nk_encoding_cache_free(cache);
  }
  nk_matching_state_free(state);
  free(str);
  nk_program_free(prog);
}

static void test_errors(const void* arg) {
  (void)arg;
  CHECK_EQ(nk_error_category(NK_ERR_MATCH_TIMEOUT), NK_ERROR_CATEGORY_LIMIT, "the timeout is an exceeded limit");
  CHECK_EQ(
    nk_error_category(NK_ERR_MATCH_INTERRUPTED),
    NK_ERROR_CATEGORY_RESOURCE,
    "an interrupt is the host taking the resources back"
  );
  const struct {
    nk_error_t err;
    const char* message;
  } cases[] = {
    {NK_ERR_MATCH_TIMEOUT, "the matching ran longer than its timeout"},
    {NK_ERR_MATCH_INTERRUPTED, "the matching was interrupted"},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const uint8_t* message = nk_error_message(cases[i].err);
    CHECK(
      message != NULL && strcmp((const char*)message, cases[i].message) == 0,
      "the message of %d: %s",
      (int)cases[i].err,
      message != NULL ? (const char*)message : "(none)"
    );
  }
}

void engine_checks_register(test_add_fn_t add) {
  add("engine_checks/timeout", test_timeout, NULL);
  add("engine_checks/interrupt", test_interrupt, NULL);
  add("engine_checks/no_timeout", test_no_timeout, NULL);
  add("engine_checks/quick_matching", test_quick_matching, NULL);
  add("engine_checks/limits_of_the_state", test_limits_of_the_state, NULL);
  add("engine_checks/state_after_a_stop", test_state_after_a_stop, NULL);
  add("engine_checks/deadline_at_the_end_of_time", test_deadline_at_the_end_of_time, NULL);
  add("engine_checks/no_match_at_a_stop", test_no_match_at_a_stop, NULL);
  add("engine_checks/checks_while_the_prefilter_passes_over", test_checks_while_the_prefilter_passes_over, NULL);
  add("engine_checks/errors", test_errors, NULL);
}
