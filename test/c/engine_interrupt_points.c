#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/error.h>
#include <naraku/internal/engine/engine.h>
#include <naraku/internal/engine/interrupt.h>
#include <naraku/internal/engine/state.h>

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

static nk_error_t run(const nk_program_t* prog, const nk_match_settings_t* settings, bool match_at, bool* matched) {
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  *matched = false;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_span_t starts = {0, match_at ? 0 : 3};
  nk_error_t err = cache == NULL ? NK_ERR_MEMORY_ALLOCATION_FAILED
                                 : nk_match(prog, settings, cache, STRING, 3, starts, false, &match, matched);
  nk_encoding_cache_free(cache);
  return err;
}

static void test_timeout(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  for (int kind = PROGRAM_JUMP_LOOP; kind <= PROGRAM_BACKTRACK_LOOP; kind++) {
    nk_program_t* prog = new_program((program_kind_t)kind, &limits);
    fake_clock_t clock = {.now = 1000, .step = 1, .calls = 0};
    nk_match_settings_t settings = {.clock = fake_clock, .clock_data = &clock};
    for (int match_at = 0; match_at < 2; match_at++) {
      clock.calls = 0;
      bool matched;
      nk_error_t err = run(prog, &settings, match_at != 0, &matched);
      CHECK_EQ(err, NK_ERR_MATCH_TIMEOUT, "program %d, match_at %d", kind, match_at);
      CHECK(!matched, "program %d: not a match", kind);
      CHECK_EQ(clock.calls, 7, "program %d, match_at %d: the calls of the clock", kind, match_at);
    }
    nk_program_free(prog);
  }
}

static void test_interrupt(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(1000);
  for (int kind = PROGRAM_JUMP_LOOP; kind <= PROGRAM_BACKTRACK_LOOP; kind++) {
    nk_program_t* prog = new_program((program_kind_t)kind, &limits);
    fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
    for (int with_clock = 0; with_clock < 2; with_clock++) {
      for (int match_at = 0; match_at < 2; match_at++) {
        interrupt_t interrupt = {.after = 3, .calls = 0};
        nk_match_settings_t settings = {
          .clock = with_clock != 0 ? fake_clock : NULL,
          .clock_data = &clock,
          .interrupt_check = interrupt_after,
          .interrupt_data = &interrupt,
        };
        clock.calls = 0;
        bool matched;
        nk_error_t err = run(prog, &settings, match_at != 0, &matched);
        CHECK_EQ(err, NK_ERR_MATCH_INTERRUPTED, "program %d, clock %d, match_at %d", kind, with_clock, match_at);
        CHECK(!matched, "program %d: not a match", kind);
        CHECK_EQ(interrupt.calls, 4, "program %d: the calls of the interrupt check", kind);
        CHECK_EQ(clock.calls, with_clock != 0 ? 3 : 0, "program %d: the calls of the clock", kind);
      }
    }
    nk_program_free(prog);
  }
}

static void test_no_timeout(const void* arg) {
  (void)arg;
  for (int with_clock = 0; with_clock < 2; with_clock++) {
    nk_match_limits_t limits = limits_with_timeout(with_clock != 0 ? 0 : 5);
    nk_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
    fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
    interrupt_t interrupt = {.after = 100, .calls = 0};
    nk_match_settings_t settings = {
      .clock = with_clock != 0 ? fake_clock : NULL,
      .clock_data = &clock,
      .interrupt_check = interrupt_after,
      .interrupt_data = &interrupt,
    };
    bool matched;
    CHECK_EQ(run(prog, &settings, false, &matched), NK_ERR_MATCH_INTERRUPTED, "clock %d", with_clock);
    CHECK_EQ(interrupt.calls, 101, "clock %d: the calls of the interrupt check", with_clock);
    CHECK_EQ(clock.calls, 0, "clock %d: the calls of the clock", with_clock);
    nk_program_free(prog);
  }
}

static void test_quick_matching(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(1);
  nk_program_t* prog = new_program(PROGRAM_MATCH, &limits);
  fake_clock_t clock = {.now = 0, .step = 1000, .calls = 0};
  interrupt_t interrupt = {.after = 0, .calls = 0};
  nk_match_settings_t settings = {
    .clock = fake_clock,
    .clock_data = &clock,
    .interrupt_check = interrupt_after,
    .interrupt_data = &interrupt,
  };
  for (int match_at = 0; match_at < 2; match_at++) {
    bool matched;
    CHECK_EQ(run(prog, &settings, match_at != 0, &matched), NK_SUCCESS, "match_at %d", match_at);
    CHECK(matched, "match_at %d: a match", match_at);
  }
  CHECK_EQ(clock.calls, 0, "the calls of the clock");
  CHECK_EQ(interrupt.calls, 0, "the calls of the interrupt check");
  nk_program_free(prog);
}

static void test_limits_of_the_settings(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(5);
  nk_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
  CHECK_EQ(nk_program_match_limits(prog)->match_timeout_ns, 5, "the timeout of the program");
  nk_program_t* plain = new_program(PROGRAM_MATCH, NULL);
  CHECK_EQ(nk_program_match_limits(plain)->match_timeout_ns, NK_DEFAULT_MATCH_TIMEOUT_NS, "the default timeout");
  CHECK_EQ(nk_program_match_limits(plain)->max_match_stack_size, NK_DEFAULT_MAX_MATCH_STACK_SIZE, "the default");
  nk_program_free(plain);
  fake_clock_t clock = {.now = 0, .step = 1, .calls = 0};
  nk_match_limits_t own = limits_with_timeout(50);
  const struct {
    const nk_match_limits_t* limits;
    size_t calls;
  } cases[] = {{NULL, 7}, {&own, 52}};
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    nk_match_settings_t settings = {.match_limits = cases[i].limits, .clock = fake_clock, .clock_data = &clock};
    clock.calls = 0;
    bool matched;
    CHECK_EQ(run(prog, &settings, false, &matched), NK_ERR_MATCH_TIMEOUT, "case %zu", i);
    CHECK_EQ(clock.calls, cases[i].calls, "case %zu: the calls of the clock", i);
  }
  nk_program_free(prog);
}

static void test_deadline_at_the_end_of_time(const void* arg) {
  (void)arg;
  nk_match_limits_t limits = limits_with_timeout(UINT64_MAX);
  nk_program_t* prog = new_program(PROGRAM_JUMP_LOOP, &limits);
  fake_clock_t clock = {.now = UINT64_MAX - 1000, .step = 1, .calls = 0};
  interrupt_t interrupt = {.after = 100, .calls = 0};
  nk_match_settings_t settings = {
    .clock = fake_clock,
    .clock_data = &clock,
    .interrupt_check = interrupt_after,
    .interrupt_data = &interrupt,
  };
  bool matched;
  CHECK_EQ(run(prog, &settings, false, &matched), NK_ERR_MATCH_INTERRUPTED, "the interrupt check stops it");
  CHECK_EQ(clock.calls, 100, "the calls of the clock");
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
    strlen(source),
    &nk_encoding_utf_8,
    nk_pattern_options_default(),
    encoding_cache,
    NULL,
    &pattern,
    &prog
  );
  if (CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source)) {
    if (prog == NULL) {
      err = nk_program_new(pattern, &nk_encoding_utf_8, encoding_cache, NULL, &prog);
    }
    CHECK(err == NK_SUCCESS && prog != NULL, "the program of %s", source);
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

static void test_backward(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("[ab]+[0-9]");
  if (prog == NULL) {
    return;
  }
  uint8_t str[32768];
  for (size_t i = 0; i < sizeof(str); i++) {
    str[i] = i % 128 == 127 ? 'x' : 'a';
  }
  size_t len = sizeof(str);
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures};
  nk_match_limits_t limits = limits_with_timeout(1);
  static const ink_engine_t engines[] = {INK_ENGINE_BACKTRACK, INK_ENGINE_PIKE};
  for (size_t i = 0; i < sizeof(engines) / sizeof(engines[0]); i++) {
    interrupt_t interrupt = {0};
    nk_match_settings_t settings = {.interrupt_check = interrupt_after, .interrupt_data = &interrupt};
    ink_match_state_t state;
    ink_match_state_init(&state, prog, &settings);
    ink_match_state_set_engine(&state, engines[i]);
    bool matched = true;
    nk_error_t err = ink_match_backward_by_state(&state, NULL, str, len, (nk_span_t){0, len}, false, &match, &matched);
    CHECK_EQ(err, NK_ERR_MATCH_INTERRUPTED, "engine %d: interrupt", (int)engines[i]);
    CHECK(!matched, "no match on interrupt");
    ink_match_state_destroy(&state);
    fake_clock_t clock = {.step = 2};
    settings = (nk_match_settings_t){.match_limits = &limits, .clock = fake_clock, .clock_data = &clock};
    ink_match_state_init(&state, prog, &settings);
    ink_match_state_set_engine(&state, engines[i]);
    err = ink_match_backward_by_state(&state, NULL, str, len, (nk_span_t){1, len}, false, &match, &matched);
    CHECK_EQ(err, NK_ERR_MATCH_TIMEOUT, "engine %d: timeout", (int)engines[i]);
    CHECK(!matched, "no match on timeout");
    ink_match_state_destroy(&state);
  }
  nk_program_free(prog);
}

static void test_iterator_retry(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("a\\K|(?=b{9000})");
  if (prog == NULL) {
    return;
  }
  uint8_t str[9002];
  memset(str, 'b', sizeof(str));
  str[0] = 'a';
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures};
  nk_match_options_t options = nk_match_options_default();
  options.upgrade_ticks = SIZE_MAX;
  interrupt_t interrupt = {0};
  nk_match_settings_t settings = {
    .match_options = &options,
    .interrupt_check = interrupt_after,
    .interrupt_data = &interrupt
  };
  ink_match_state_t state;
  ink_match_state_init(&state, prog, &settings);
  ink_match_state_set_engine(&state, INK_ENGINE_BACKTRACK);
  bool matched;
  for (size_t start = 1; start <= 2; start++) {
    nk_span_t starts = {start, sizeof(str)};
    nk_error_t err = ink_match_by_state(&state, NULL, str, sizeof(str), starts, false, &match, &matched);
    CHECK_EQ(err, NK_SUCCESS, "independent search at %zu", start);
    CHECK(matched && captures[0].begin == start && captures[0].end == start, "empty match at %zu", start);
  }
  ink_match_state_destroy(&state);
  CHECK_EQ(interrupt.calls, 0, "no interrupt point in either search alone");
  nk_match_iter_t iter;
  nk_match_iter_init(&iter, prog, &settings, NULL, str, sizeof(str), (nk_span_t){0, sizeof(str)}, false);
  ink_match_state_set_engine(ink_match_iter_state(&iter), INK_ENGINE_BACKTRACK);
  nk_error_t err = nk_match_iter_next(&iter, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "first match");
  CHECK(matched && captures[0].begin == 1 && captures[0].end == 1 && match.tried_at == 0, "empty match after a");
  err = nk_match_iter_next(&iter, &match, &matched);
  CHECK_EQ(err, NK_ERR_MATCH_INTERRUPTED, "interrupt across the duplicate and the next match");
  CHECK(!matched, "no match after interruption");
  nk_match_iter_destroy(&iter);
  nk_program_free(prog);
}

static void test_backward_upgrade_ticks(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("a[bx]c");
  if (prog == NULL) {
    return;
  }
  size_t attempts = 3 * INK_INTERRUPT_POINT_TICKS + 7;
  size_t len = attempts + 2;
  uint8_t* str = test_xmalloc(len);
  memset(str, 'a', len);
  nk_span_t captures[1];
  nk_match_t match = {.captures = captures};
  nk_match_options_t options = nk_match_options_default();
  options.upgrade_len = len;
  options.upgrade_ticks = SIZE_MAX;
  interrupt_t interrupt = {.after = SIZE_MAX};
  nk_match_settings_t settings = {
    .match_options = &options,
    .interrupt_check = interrupt_after,
    .interrupt_data = &interrupt
  };
  ink_match_state_t state;
  ink_match_state_init(&state, prog, &settings);
  bool matched;
  nk_error_t err = ink_match_backward_by_state(&state, NULL, str, len, (nk_span_t){0, 0}, false, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "one attempt");
  size_t ticks = ink_program_accumulated_ticks(prog);
  CHECK(ticks > 0, "the fast compile took ticks");
  err = ink_match_backward_by_state(&state, NULL, str, len, (nk_span_t){0, attempts - 1}, false, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "all attempts");
  CHECK_EQ(interrupt.calls, attempts * ticks / INK_INTERRUPT_POINT_TICKS, "interrupt points");
  CHECK_EQ(ink_program_accumulated_ticks(prog), (attempts + 1) * ticks, "each attempt counted once");

  interrupt = (interrupt_t){.after = 1};
  size_t before = ink_program_accumulated_ticks(prog);
  err = ink_match_backward_by_state(&state, NULL, str, len, (nk_span_t){0, attempts - 1}, false, &match, &matched);
  CHECK_EQ(err, NK_ERR_MATCH_INTERRUPTED, "stop at the second interrupt point");
  CHECK_EQ(ink_program_accumulated_ticks(prog) - before, 2 * INK_INTERRUPT_POINT_TICKS, "ticks until interruption");
  before = ink_program_accumulated_ticks(prog);
  ink_match_state_destroy(&state);
  options.upgrade_ticks = before + INK_INTERRUPT_POINT_TICKS + 3;
  interrupt = (interrupt_t){.after = SIZE_MAX};
  ink_match_state_init(&state, prog, &settings);
  err = ink_match_backward_by_state(&state, NULL, str, len, (nk_span_t){0, attempts - 1}, false, &match, &matched);
  CHECK_EQ(err, NK_SUCCESS, "restart after an interrupt point");
  CHECK(!matched && !ink_program_body(prog)->fast_compile, "upgraded during the backward search");
  CHECK_EQ(
    ink_program_accumulated_ticks(prog),
    before + 2 * INK_INTERRUPT_POINT_TICKS,
    "upgrade at the next interrupt point"
  );
  free(str);
  ink_match_state_destroy(&state);
  nk_program_free(prog);
}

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
  CHECK_EQ(ink_program_upgrade(prog, cache, &full), NK_SUCCESS, "the upgrade");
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
  for (size_t e = 0; e < sizeof(engines) / sizeof(engines[0]); e++) {
    for (int match_at = 0; match_at < 2; match_at++) {
      for (int stop = STOP_BY_TIMEOUT; stop <= NO_STOP; stop++) {
        fake_clock_t clock = {.now = 0, .step = 1000000, .calls = 0};
        interrupt_t interrupt = {.after = 1, .calls = 0};
        nk_match_settings_t settings = {
          .match_limits = stop == NO_STOP ? NULL : &limits,
          .clock = stop == STOP_BY_TIMEOUT ? fake_clock : NULL,
          .clock_data = &clock,
          .interrupt_check = stop == STOP_BY_INTERRUPT ? interrupt_after : NULL,
          .interrupt_data = &interrupt,
        };
        nk_span_t captures[1] = {{UNWRITTEN, UNWRITTEN}};
        nk_match_t match = {.captures = captures, .tried_at = UNWRITTEN};
        bool matched = true;
        ink_match_state_t state;
        ink_match_state_init(&state, prog, &settings);
        ink_match_state_set_engine(&state, engines[e]);
        nk_span_t starts = {0, match_at != 0 ? 0 : len};
        nk_error_t err = ink_match_by_state(&state, cache, str, len, starts, false, &match, &matched);
        uint32_t engines_used = ink_match_state_engines_used(&state);
        ink_match_state_destroy(&state);
        const char* name = stop == STOP_BY_TIMEOUT ? "timeout" : stop == STOP_BY_INTERRUPT ? "interrupt" : "no stop";
        CHECK_EQ(
          engines_used,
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
            captures[0].begin == 0 && captures[0].end == 1 && match.tried_at == 0,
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
          captures[0].begin == UNWRITTEN && captures[0].end == UNWRITTEN && match.tried_at == UNWRITTEN,
          "engine %d, match_at %d, %s: the match is not written (%zu, %zu, tried at %zu)",
          (int)engines[e],
          match_at,
          name,
          captures[0].begin,
          captures[0].end,
          match.tried_at
        );
      }
    }
  }
  free(str);
  nk_program_free(prog);
  nk_encoding_cache_free(cache);
}

typedef enum { ONE_PASS_BY_STATE, ONE_PASS_BY_API, VM_BY_STATE } one_pass_path_t;

// The run of the first group takes a tick for each digit after the first, both
// one-pass and by the virtual machine.
static void test_one_pass_interrupt_points(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("(\\d+)-(\\d+)");
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  const ink_program_body_t* full = NULL;
  if (
    !CHECK(prog != NULL && cache != NULL, "the program and the encoding cache") ||
    !CHECK_EQ(ink_program_upgrade(prog, cache, &full), NK_SUCCESS, "the upgrade") ||
    !CHECK(full->one_pass, "a one-pass program")
  ) {
    nk_encoding_cache_free(cache);
    nk_program_free(prog);
    return;
  }
  static const char* const path_names[] = {"one-pass", "one-pass by nk_match", "the virtual machine"};
  nk_match_limits_t limits = limits_with_timeout(1);
  for (size_t points = 1; points <= 2; points++) {
    for (size_t extra = 0; extra < 2; extra++) {
      size_t ticks = points * INK_INTERRUPT_POINT_TICKS + (extra == 0 ? 0 : INK_INTERRUPT_POINT_TICKS - 1);
      size_t len = ticks + 3;
      uint8_t* str = test_xmalloc(len);
      memset(str, '1', len - 2);
      memcpy(str + len - 2, "-2", 2);
      for (int path = ONE_PASS_BY_STATE; path <= VM_BY_STATE; path++) {
        for (int match_at = 0; match_at < 2; match_at++) {
          if (path == ONE_PASS_BY_API && match_at == 0) {
            continue;
          }
          for (int stop = STOP_BY_TIMEOUT; stop <= NO_STOP; stop++) {
            fake_clock_t clock = {.now = 0, .step = 1000000, .calls = 0};
            interrupt_t interrupt = {.after = stop == STOP_BY_INTERRUPT ? 1 : SIZE_MAX, .calls = 0};
            nk_match_settings_t settings = {
              .match_limits = stop == STOP_BY_TIMEOUT ? &limits : NULL,
              .clock = stop == STOP_BY_TIMEOUT ? fake_clock : NULL,
              .clock_data = &clock,
              .interrupt_check = stop == STOP_BY_TIMEOUT ? NULL : interrupt_after,
              .interrupt_data = &interrupt,
            };
            nk_span_t captures[3];
            for (size_t i = 0; i < 3; i++) {
              captures[i] = (nk_span_t){UNWRITTEN, UNWRITTEN};
            }
            nk_match_t match = {.captures = captures, .tried_at = UNWRITTEN};
            bool matched = false;
            nk_span_t starts = {0, match_at != 0 ? 0 : len};
            nk_error_t err;
            if (path == ONE_PASS_BY_API) {
              err = nk_match(prog, &settings, cache, str, len, starts, false, &match, &matched);
            } else {
              ink_match_state_t state;
              ink_match_state_init(&state, prog, &settings);
              if (path == VM_BY_STATE) {
                ink_match_state_set_memo_mode(&state, INK_MEMO_NEVER);
              }
              CHECK_EQ(ink_vm_one_pass(full, &state, &match), path != VM_BY_STATE, "%s: the path", path_names[path]);
              err = ink_match_by_state(&state, cache, str, len, starts, false, &match, &matched);
              ink_match_state_destroy(&state);
            }
            const char* name = stop == STOP_BY_TIMEOUT     ? "timeout"
                               : stop == STOP_BY_INTERRUPT ? "interrupt"
                                                           : "no stop";
            bool stops = stop != NO_STOP && points == 2;
            nk_error_t want = !stops                    ? NK_SUCCESS
                              : stop == STOP_BY_TIMEOUT ? NK_ERR_MATCH_TIMEOUT
                                                        : NK_ERR_MATCH_INTERRUPTED;
            CHECK_EQ(err, want, "%zu ticks, %s, match_at %d, %s", ticks, path_names[path], match_at, name);
            CHECK_EQ(
              stop == STOP_BY_TIMEOUT ? clock.calls : interrupt.calls,
              points,
              "%zu ticks, %s, match_at %d, %s: the interrupt points",
              ticks,
              path_names[path],
              match_at,
              name
            );
            CHECK_EQ(
              matched,
              !stops,
              "%zu ticks, %s, match_at %d, %s: a match",
              ticks,
              path_names[path],
              match_at,
              name
            );
            if (stops) {
              CHECK(
                captures[0].begin == UNWRITTEN && captures[1].begin == UNWRITTEN && captures[2].begin == UNWRITTEN &&
                  match.tried_at == UNWRITTEN,
                "%zu ticks, %s, match_at %d, %s: the match is not written",
                ticks,
                path_names[path],
                match_at,
                name
              );
            } else {
              CHECK(
                captures[0].begin == 0 && captures[0].end == len && captures[1].end == len - 2 &&
                  captures[2].begin == len - 1,
                "%zu ticks, %s, match_at %d, %s: the match",
                ticks,
                path_names[path],
                match_at,
                name
              );
            }
          }
        }
      }
      free(str);
    }
  }
  nk_encoding_cache_free(cache);
  nk_program_free(prog);
}

typedef enum { EXISTS_BY_STATE, EXISTS_BY_API, EXISTS_BY_DFA } exists_path_t;

// The try of the virtual machine at the first `a` fails, and the DFA then reads
// the string, reaching an interrupt point for each
// `INK_INTERRUPT_POINT_DFA_BYTES` of it.
static void test_exists_interrupt_points(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("a\\d+");
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  const ink_program_body_t* full = NULL;
  if (
    !CHECK(prog != NULL && cache != NULL, "the program and the encoding cache") ||
    !CHECK_EQ(ink_program_upgrade(prog, cache, &full), NK_SUCCESS, "the upgrade") ||
    !CHECK(full->one_pass_exists, "a program of `one_pass_exists`")
  ) {
    nk_encoding_cache_free(cache);
    nk_program_free(prog);
    return;
  }
  static const char* const path_names[] = {"one-pass", "one-pass by nk_match", "the DFA"};
  nk_match_limits_t limits = limits_with_timeout(1);
  for (size_t points = 1; points <= 2; points++) {
    size_t len = points * INK_INTERRUPT_POINT_DFA_BYTES + INK_INTERRUPT_POINT_DFA_BYTES / 2;
    uint8_t* str = test_xmalloc(len);
    memset(str, 'a', len - 1);
    str[len - 1] = '1';
    for (int path = EXISTS_BY_STATE; path <= EXISTS_BY_DFA; path++) {
      for (int stop = STOP_BY_TIMEOUT; stop <= NO_STOP; stop++) {
        fake_clock_t clock = {.now = 0, .step = 1000000, .calls = 0};
        interrupt_t interrupt = {.after = stop == STOP_BY_INTERRUPT ? 1 : SIZE_MAX, .calls = 0};
        nk_match_settings_t settings = {
          .match_limits = stop == STOP_BY_TIMEOUT ? &limits : NULL,
          .clock = stop == STOP_BY_TIMEOUT ? fake_clock : NULL,
          .clock_data = &clock,
          .interrupt_check = stop == STOP_BY_TIMEOUT ? NULL : interrupt_after,
          .interrupt_data = &interrupt,
        };
        bool matched = false;
        nk_span_t starts = {0, len};
        nk_error_t err;
        const char* name = stop == STOP_BY_TIMEOUT ? "timeout" : stop == STOP_BY_INTERRUPT ? "interrupt" : "no stop";
        if (path == EXISTS_BY_API) {
          err = nk_match(prog, &settings, cache, str, len, starts, false, NULL, &matched);
        } else {
          ink_match_state_t state;
          ink_match_state_init(&state, prog, &settings);
          if (path == EXISTS_BY_DFA) {
            ink_match_state_set_memo_mode(&state, INK_MEMO_NEVER);
          }
          err = ink_match_by_state(&state, cache, str, len, starts, false, NULL, &matched);
          CHECK_EQ(
            (ink_match_state_engines_used(&state) >> INK_ENGINE_BACKTRACK) & 1,
            path == EXISTS_BY_STATE,
            "%zu bytes, %s, %s: by the virtual machine",
            len,
            path_names[path],
            name
          );
          ink_match_state_destroy(&state);
        }
        bool stops = stop != NO_STOP && points == 2;
        nk_error_t want = !stops                    ? NK_SUCCESS
                          : stop == STOP_BY_TIMEOUT ? NK_ERR_MATCH_TIMEOUT
                                                    : NK_ERR_MATCH_INTERRUPTED;
        CHECK_EQ(err, want, "%zu bytes, %s, %s", len, path_names[path], name);
        CHECK_EQ(
          stop == STOP_BY_TIMEOUT ? clock.calls : interrupt.calls,
          points,
          "%zu bytes, %s, %s: the interrupt points",
          len,
          path_names[path],
          name
        );
        CHECK_EQ(matched, !stops, "%zu bytes, %s, %s: a match", len, path_names[path], name);
      }
    }
    free(str);
  }
  nk_encoding_cache_free(cache);
  nk_program_free(prog);
}

// The positions that the prefilter passes over take ticks, so the interrupt points
// are reached once for each `INK_INTERRUPT_POINT_TICKS` of them.
static void test_interrupt_points_while_the_prefilter_passes_over(const void* arg) {
  (void)arg;
  nk_program_t* prog = compile("xy\\d");
  if (prog == NULL) {
    return;
  }
  size_t len = (size_t)1 << 20;
  uint8_t* str = (uint8_t*)malloc(len);
  if (CHECK(str != NULL, "the string")) {
    memset(str, 'z', len);
    for (size_t at = 0; at < len; at += (size_t)1 << 16) {
      str[at + ((size_t)1 << 16) - 2] = 'x';
      str[at + ((size_t)1 << 16) - 1] = 'y';
    }
    interrupt_t interrupt = {.after = SIZE_MAX, .calls = 0};
    nk_match_settings_t settings = {.interrupt_check = interrupt_after, .interrupt_data = &interrupt};
    ink_match_state_t state;
    ink_match_state_init(&state, prog, &settings);
    ink_match_state_set_engine(&state, INK_ENGINE_BACKTRACK);
    nk_encoding_cache_t* cache = nk_encoding_cache_new();
    nk_span_t captures[1];
    nk_match_t match = {.captures = captures, .tried_at = 0};
    bool matched = true;
    if (CHECK(cache != NULL, "the encoding cache")) {
      nk_span_t starts = {0, len};
      CHECK_EQ(ink_match_by_state(&state, cache, str, len, starts, false, &match, &matched), NK_SUCCESS, "nk_match");
      CHECK(!matched, "no match");
      CHECK_EQ(interrupt.calls, 64, "the calls of the interrupt check, one for each 2^14 bytes");
    }
    nk_encoding_cache_free(cache);
    ink_match_state_destroy(&state);
  }
  free(str);
  nk_program_free(prog);
}

static void test_literal_interrupted(const void* arg) {
  (void)arg;
  static const char* const sources[] = {"q", "\\d+"};
  size_t len = 3 * INK_INTERRUPT_POINT_SCAN_BYTES;
  uint8_t* str = (uint8_t*)malloc(len);
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  if (CHECK(str != NULL && cache != NULL, "the string and the encoding cache")) {
    memset(str, 'z', len);
    for (size_t i = 0; i < sizeof(sources) / sizeof(sources[0]); i++) {
      nk_program_t* prog = compile(sources[i]);
      if (prog == NULL) {
        continue;
      }
      CHECK(ink_program_body(prog)->search_method == INK_SEARCH_LITERAL, "/%s/ as a literal", sources[i]);
      interrupt_t interrupt = {.after = 0, .calls = 0};
      nk_match_settings_t settings = {.interrupt_check = interrupt_after, .interrupt_data = &interrupt};
      bool matched = true;
      nk_span_t starts = {0, len};
      CHECK_EQ(
        nk_match(prog, &settings, cache, str, len, starts, false, NULL, &matched),
        NK_ERR_MATCH_INTERRUPTED,
        "/%s/ interrupted",
        sources[i]
      );
      CHECK(!matched, "/%s/: not a match", sources[i]);
      nk_match_limits_t limits = limits_with_timeout(5);
      fake_clock_t clock = {.now = 1000, .step = 10, .calls = 0};
      nk_match_settings_t timed = {.match_limits = &limits, .clock = fake_clock, .clock_data = &clock};
      matched = true;
      CHECK_EQ(
        nk_match(prog, &timed, cache, str, len, starts, false, NULL, &matched),
        NK_ERR_MATCH_TIMEOUT,
        "/%s/ past the timeout",
        sources[i]
      );
      CHECK(!matched, "/%s/: not a match past the timeout", sources[i]);
      nk_program_free(prog);
    }
  }
  nk_encoding_cache_free(cache);
  free(str);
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

void engine_interrupt_points_register(test_add_fn_t add) {
  add("engine_interrupt_points/timeout", test_timeout, NULL);
  add("engine_interrupt_points/interrupt", test_interrupt, NULL);
  add("engine_interrupt_points/no_timeout", test_no_timeout, NULL);
  add("engine_interrupt_points/quick_matching", test_quick_matching, NULL);
  add("engine_interrupt_points/limits_of_the_settings", test_limits_of_the_settings, NULL);
  add("engine_interrupt_points/deadline_at_the_end_of_time", test_deadline_at_the_end_of_time, NULL);
  add("engine_interrupt_points/iterator_retry", test_iterator_retry, NULL);
  add("engine_interrupt_points/backward", test_backward, NULL);
  add("engine_interrupt_points/backward_upgrade_ticks", test_backward_upgrade_ticks, NULL);
  add("engine_interrupt_points/no_match_at_a_stop", test_no_match_at_a_stop, NULL);
  add("engine_interrupt_points/one_pass_interrupt_points", test_one_pass_interrupt_points, NULL);
  add("engine_interrupt_points/exists_interrupt_points", test_exists_interrupt_points, NULL);
  add(
    "engine_interrupt_points/interrupt_points_while_the_prefilter_passes_over",
    test_interrupt_points_while_the_prefilter_passes_over,
    NULL
  );
  add("engine_interrupt_points/literal_interrupted", test_literal_interrupted, NULL);
  add("engine_interrupt_points/errors", test_errors, NULL);
}
