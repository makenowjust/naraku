/**
 * The check points of the matchings (naraku/internal/engine_check.h): a
 * program whose loop never ends, by a move to a label or by a backtrack,
 * stops at its timeout by the clock of the host, or when its interrupt check
 * says so, by a search or a matching from a position. The clock of the tests
 * is a fake one whose time goes on by a step at each call, so that a timeout
 * comes after a number of the check points. The deadline is set at the first
 * check point (a matching that ends before it does not read the clock),
 * there is no timeout without a clock or with a timeout of 0, the limits of
 * the state replace those of the program, and the state can be used again
 * after a matching that stopped. A matching that stops writes no match, by
 * each engine, even where it found one before it stopped.
 */

#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/compile.h>
#include <naraku/internal/engine.h>
#include <naraku/syntax.h>

#include <stdlib.h>
#include <string.h>

// A fake clock: the time goes on by `step` at each of the `calls`.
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

// An interrupt check that stops the matching at each of its calls after the
// first `after`.
typedef struct {
  size_t after;
  size_t calls;
} interrupt_t;

static bool interrupt_after(void* user_data) {
  interrupt_t* interrupt = (interrupt_t*)user_data;
  return ++interrupt->calls > interrupt->after;
}

// The opcode of the name `name`.
static uint32_t opcode(const char* name) {
  for (size_t op = 0; op < ink_insn_count(); op++) {
    if (strcmp(ink_insn_name(op), name) == 0) {
      return (uint32_t)op;
    }
  }
  CHECK(false, "no opcode %s", name);
  return 0;
}

// The programs: a loop by a move to a label (`JUMP 0`), a loop by a
// backtrack (`PUSH 0; FAIL`: the choice comes back to the push), and a match.
typedef enum {
  PROGRAM_JUMP_LOOP,
  PROGRAM_BACKTRACK_LOOP,
  PROGRAM_MATCH,
} program_kind_t;

static ink_program_t* new_program(program_kind_t kind, const nk_match_limits_t* limits) {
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
  ink_program_t* prog = NULL;
  nk_error_t err = ink_program_new(&nk_encoding_utf_8, &desc, &prog);
  CHECK_EQ(err, NK_SUCCESS, "ink_program_new of the program %d", (int)kind);
  return prog;
}

// The limits with the timeout `timeout_ns`.
static nk_match_limits_t limits_with_timeout(uint64_t timeout_ns) {
  nk_match_limits_t limits = nk_match_limits_default();
  limits.match_timeout_ns = timeout_ns;
  return limits;
}

static const uint8_t STRING[] = "abc";

// A search of `STRING` by `prog` with `state` (from a position if
// `match_at`): its error, and whether it matched.
static nk_error_t run(const ink_program_t* prog, ink_matching_state_t* state, bool match_at, bool* matched) {
  size_t captures[2];
  ink_match_t match = {.captures = captures, .tried_at = 0};
  *matched = false;
  if (match_at) {
    return ink_match_at(prog, state, STRING, 3, 0, 0, &match, matched);
  }
  return ink_search(prog, state, STRING, 3, 0, 0, &match, matched);
}

static ink_matching_state_t* new_state(void) {
  ink_matching_state_t* state = NULL;
  CHECK_EQ(ink_matching_state_new(&state), NK_SUCCESS, "ink_matching_state_new");
  return state;
}

// A loop stops at its timeout: the first check point sets the deadline to
// the time plus the timeout (5 steps of the clock), and the check point
// after it is past it. A search and a matching from a position alike, again
// by the same state, from a later time of the clock.
static void test_timeout(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  for (int kind = PROGRAM_JUMP_LOOP; kind <= PROGRAM_BACKTRACK_LOOP; kind++) {
    ink_program_t* prog = new_program((program_kind_t)kind, &limits);
    ink_matching_state_t* state = new_state();
    fake_clock_t clock = {.now = 1000, .step = 1, .calls = 0};
    ink_matching_state_set_clock(state, fake_clock, &clock);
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
    ink_matching_state_free(state);
    ink_program_free(prog);
  }
}

// A loop stops when the interrupt check says so, with or without a clock.
static void test_interrupt(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(1000);
  for (int kind = PROGRAM_JUMP_LOOP; kind <= PROGRAM_BACKTRACK_LOOP; kind++) {
    ink_program_t* prog = new_program((program_kind_t)kind, &limits);
    ink_matching_state_t* state = new_state();
    fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
    for (int with_clock = 0; with_clock < 2; with_clock++) {
      ink_matching_state_set_clock(state, with_clock != 0 ? fake_clock : NULL, &clock);
      for (int match_at = 0; match_at < 2; match_at++) {
        interrupt_t interrupt = {.after = 3, .calls = 0};
        ink_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
        clock.calls = 0;
        bool matched;
        nk_error_t err = run(prog, state, match_at != 0, &matched);
        CHECK_EQ(err, NK_ERR_MATCH_INTERRUPTED, "program %d, clock %d, match_at %d", kind, with_clock, match_at);
        CHECK(!matched, "program %d: not a match", kind);
        CHECK_EQ(interrupt.calls, 4, "program %d: the calls of the interrupt check", kind);
        CHECK_EQ(clock.calls, with_clock != 0 ? 3 : 0, "program %d: the calls of the clock", kind);
      }
    }
    ink_matching_state_free(state);
    ink_program_free(prog);
  }
}

// No timeout without a clock, or with a timeout of 0 (the clock is not read):
// the loop runs on until the interrupt check stops it.
static void test_no_timeout(const void* arg) {
  (void)arg;
  for (int with_clock = 0; with_clock < 2; with_clock++) {
    nk_match_limits_t limits = limits_with_timeout(with_clock != 0 ? 0 : 5);
    ink_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
    ink_matching_state_t* state = new_state();
    fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
    if (with_clock != 0) {
      ink_matching_state_set_clock(state, fake_clock, &clock);
    }
    interrupt_t interrupt = {.after = 100, .calls = 0};
    ink_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
    bool matched;
    CHECK_EQ(run(prog, state, false, &matched), NK_ERR_MATCH_INTERRUPTED, "clock %d", with_clock);
    CHECK_EQ(interrupt.calls, 101, "clock %d: the calls of the interrupt check", with_clock);
    CHECK_EQ(clock.calls, 0, "clock %d: the calls of the clock", with_clock);
    ink_matching_state_free(state);
    ink_program_free(prog);
  }
}

// A matching that ends before its first check point reads no clock and
// calls no interrupt check, even one that would stop it.
static void test_quick_matching(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(1);
  ink_program_t* prog = new_program(PROGRAM_MATCH, &limits);
  ink_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = 0, .step = 1000, .calls = 0};
  ink_matching_state_set_clock(state, fake_clock, &clock);
  interrupt_t interrupt = {.after = 0, .calls = 0};
  ink_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
  for (int match_at = 0; match_at < 2; match_at++) {
    bool matched;
    CHECK_EQ(run(prog, state, match_at != 0, &matched), NK_SUCCESS, "match_at %d", match_at);
    CHECK(matched, "match_at %d: a match", match_at);
  }
  CHECK_EQ(clock.calls, 0, "the calls of the clock");
  CHECK_EQ(interrupt.calls, 0, "the calls of the interrupt check");
  ink_matching_state_free(state);
  ink_program_free(prog);
}

// The limits of the state replace those of the program, until they are
// taken away; the program keeps its own (the defaults without any).
static void test_limits_of_the_state(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  ink_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
  CHECK_EQ(ink_program_match_limits(prog)->match_timeout_ns, 5, "the timeout of the program");
  ink_program_t* plain = new_program(PROGRAM_MATCH, NULL);
  CHECK_EQ(ink_program_match_limits(plain)->match_timeout_ns, NK_DEFAULT_MATCH_TIMEOUT_NS, "the default timeout");
  CHECK_EQ(ink_program_match_limits(plain)->max_match_stack_size, NK_DEFAULT_MAX_MATCH_STACK_SIZE, "the default");
  ink_program_free(plain);
  ink_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
  ink_matching_state_set_clock(state, fake_clock, &clock);
  nk_match_limits_t own = limits_with_timeout(50);
  const struct {
    const nk_match_limits_t* limits;
    size_t calls;
  } cases[] = {{NULL, 7}, {&own, 52}, {NULL, 7}};
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    ink_matching_state_set_match_limits(state, cases[i].limits);
    clock.calls = 0;
    bool matched;
    CHECK_EQ(run(prog, state, false, &matched), NK_ERR_MATCH_TIMEOUT, "case %zu", i);
    CHECK_EQ(clock.calls, cases[i].calls, "case %zu: the calls of the clock", i);
  }
  ink_matching_state_free(state);
  ink_program_free(prog);
}

// The state can be used again after a matching that stopped: the next
// matching by another program matches.
static void test_state_after_a_stop(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  ink_program_t* loop = new_program(PROGRAM_BACKTRACK_LOOP, &limits);
  ink_program_t* match = new_program(PROGRAM_MATCH, &limits);
  ink_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
  ink_matching_state_set_clock(state, fake_clock, &clock);
  for (int memo_mode = INK_MEMO_AUTO; memo_mode <= INK_MEMO_NEVER; memo_mode++) {
    ink_matching_state_set_memo_mode(state, (ink_memo_mode_t)memo_mode);
    bool matched;
    CHECK_EQ(run(loop, state, false, &matched), NK_ERR_MATCH_TIMEOUT, "memo mode %d", memo_mode);
    CHECK_EQ(run(match, state, false, &matched), NK_SUCCESS, "memo mode %d: after the stop", memo_mode);
    CHECK(matched, "memo mode %d: a match after the stop", memo_mode);
  }
  ink_matching_state_free(state);
  ink_program_free(match);
  ink_program_free(loop);
}

// A deadline past the largest time is the largest time: no timeout.
static void test_deadline_at_the_end_of_time(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(UINT64_MAX);
  ink_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
  ink_matching_state_t* state = new_state();
  fake_clock_t clock = {.now = UINT64_MAX - 1000, .step = 1, .calls = 0};
  ink_matching_state_set_clock(state, fake_clock, &clock);
  interrupt_t interrupt = {.after = 100, .calls = 0};
  ink_matching_state_set_interrupt_check(state, interrupt_after, &interrupt);
  bool matched;
  CHECK_EQ(run(prog, state, false, &matched), NK_ERR_MATCH_INTERRUPTED, "the interrupt check stops it");
  CHECK_EQ(clock.calls, 100, "the calls of the clock");
  ink_matching_state_free(state);
  ink_program_free(prog);
}

// The program of the pattern `source` in UTF-8, by the parser and the
// compiler (with the optimizations), or NULL.
static ink_program_t* compile(const char* source) {
  const uint8_t* pattern = (const uint8_t*)source;
  nk_parser_t parser;
  nk_error_t err =
    nk_parser_init(pattern, pattern + strlen(source), &nk_encoding_utf_8, nk_parser_options_default(), &parser);
  if (!CHECK_EQ(err, NK_SUCCESS, "nk_parser_init of %s", source)) {
    return NULL;
  }
  nk_node_t* root = NULL;
  err = nk_parser_parse(&parser, &root);
  if (err == NK_SUCCESS) {
    err = nk_parser_postprocess(&parser, root);
  }
  ink_program_t* prog = NULL;
  if (CHECK_EQ(err, NK_SUCCESS, "the parsing of %s", source)) {
    ink_compiler_t compiler;
    ink_compiler_init(&compiler, (size_t)1 << 30);
    ink_compile_options_t options = {
      .optimize = true,
      .max_linear_memo_keys_per_char = INK_LOWERING_DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
    };
    nk_encoding_cache_t* encoding_cache = nk_encoding_cache_new();
    if (CHECK(encoding_cache != NULL, "the encoding cache")) {
      err = ink_program_of(&compiler, &parser, root, &nk_encoding_utf_8, encoding_cache, &options, &prog);
      CHECK_EQ(err, NK_SUCCESS, "the compiling of %s", source);
      nk_encoding_cache_free(encoding_cache);
    }
    ink_compiler_free(&compiler);
  }
  nk_parser_free(&parser);
  return prog;
}

// A value of the output that no matching writes.
#define UNWRITTEN ((size_t)0x5a5a5a5a)

// The stops of `test_no_match_at_a_stop`.
typedef enum {
  STOP_BY_TIMEOUT,
  STOP_BY_INTERRUPT,
  NO_STOP,
} stop_t;

// A matching that stops writes no match (not `*matched`, nor the groups and
// the position tried from), even where its engine found one before it
// stopped: after the match of `a`, the Pike VM and the DFA go on for one of
// `[a-z]*\d`, which comes first, through the long string. Each engine, by a
// search and a matching from a position, stops at its timeout and at an
// interrupt (at its second check point), then matches `a` without them.
static void test_no_match_at_a_stop(const void* arg) {
  (void)arg;
  ink_program_t* prog = compile("\\A(?:[a-z]*\\d|a)");
  if (prog == NULL) {
    return;
  }
  CHECK_EQ(ink_program_num_captures(prog), 0, "no groups");
  CHECK(ink_program_has_nfa(prog), "an NFA, for the Pike VM");
  CHECK(ink_program_has_dfa(prog), "a DFA");
  size_t len = 1 + ((size_t)1 << 20);
  uint8_t* str = (uint8_t*)malloc(len);
  if (!CHECK(str != NULL, "the string")) {
    ink_program_free(prog);
    return;
  }
  str[0] = 'a';
  memset(str + 1, 'b', len - 1);
  static const ink_engine_t engines[] = {INK_ENGINE_BACKTRACK, INK_ENGINE_PIKE, INK_ENGINE_DFA};
  nk_match_limits_t limits = limits_with_timeout(1);
  ink_matching_state_t* state = new_state();
  for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
    ink_matching_state_set_engine(state, engines[e]);
    for (int match_at = 0; match_at < 2; match_at++) {
      for (int stop = STOP_BY_TIMEOUT; stop <= NO_STOP; stop++) {
        fake_clock_t clock = {.now = 0, .step = 1000000, .calls = 0};
        interrupt_t interrupt = {.after = 1, .calls = 0};
        ink_matching_state_set_clock(state, stop == STOP_BY_TIMEOUT ? fake_clock : NULL, &clock);
        ink_matching_state_set_interrupt_check(state, stop == STOP_BY_INTERRUPT ? interrupt_after : NULL, &interrupt);
        ink_matching_state_set_match_limits(state, stop == NO_STOP ? NULL : &limits);
        size_t captures[2] = {UNWRITTEN, UNWRITTEN};
        ink_match_t match = {.captures = captures, .tried_at = UNWRITTEN};
        bool matched = true;
        nk_error_t err = match_at != 0 ? ink_match_at(prog, state, str, len, 0, 0, &match, &matched)
                                       : ink_search(prog, state, str, len, 0, 0, &match, &matched);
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
  ink_matching_state_free(state);
  free(str);
  ink_program_free(prog);
}

// The errors of the stops: their kinds and their messages.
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
  add("engine_checks/errors", test_errors, NULL);
}
