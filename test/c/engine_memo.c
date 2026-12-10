#include "test_support.h"

#include <naraku/engine.h>
#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_state.h>

#include <string.h>

static uint32_t opcode(const char* name) {
  for (size_t op = 0; op < ink_insn_count(); op++) {
    if (strcmp(ink_insn_name(op), name) == 0) {
      return (uint32_t)op;
    }
  }
  CHECK(false, "no opcode %s", name);
  return 0;
}

static const uint8_t A[] = "a";
static const uint8_t B[] = "b";
static const uint8_t BC[] = "bc";
static const ink_bytes_t STRS[] = {{.bytes = A, .len = 1}, {.bytes = B, .len = 1}, {.bytes = BC, .len = 2}};

// `\A(?:|a)(?=(a?b))bc`, whose memo location is after `a?` in the lookahead.
static nk_program_t* new_program(size_t num_captures) {
  static const struct {
    const char* name;
    uint32_t arg;
  } program[] = {
    {"begin_string", 0},
    {"push", 12},
    {"look_begin", 0},
    {"capture_begin", 1},
    {"push", 6},
    {"str", 0},
    {"memo", 0},
    {"str", 1},
    {"capture_end", 1},
    {"look_end", 0},
    {"str", 2},
    {"match", 0},
    {"str", 0},
    {"jump", 2},
  };
  enum { NUM_INSNS = sizeof(program) / sizeof(program[0]) };
  ink_insn_t insns[NUM_INSNS];
  for (size_t i = 0; i < NUM_INSNS; i++) {
    CHECK(ink_insn_encode(opcode(program[i].name), &program[i].arg, &insns[i]), "the instruction %zu", i);
  }
  static const ink_memo_location_t LOCATIONS[] = {
    {.dep_begin = 0, .num_deps = 0, .look_end = 9, .look_captures = 1},
  };
  ink_program_desc_t desc = {
    .insns = insns,
    .num_insns = NUM_INSNS,
    .strs = STRS,
    .num_strs = sizeof(STRS) / sizeof(STRS[0]),
    .num_looks = 1,
    .num_captures = num_captures,
    .memo_locations = LOCATIONS,
    .num_memo_locations = 1,
    .prefilter =
      {.kind = INK_PREFILTER_NONE, .max_to_end = INK_PREFILTER_NO_BOUND, .max_reach = INK_PREFILTER_NO_BOUND},
  };
  nk_program_t* prog = NULL;
  nk_error_t err = ink_program_new(&nk_encoding_utf_8, &desc, &prog);
  CHECK_EQ(err, NK_SUCCESS, "ink_program_new of %zu groups", num_captures);
  return prog;
}

static void check_search(
  const nk_program_t* prog,
  nk_matching_state_t* state,
  const char* str,
  size_t end,
  size_t begin1,
  size_t end1,
  size_t shift
) {
  size_t captures[6];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  size_t len = strlen(str);
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_error_t err = cache == NULL ? NK_ERR_MEMORY_ALLOCATION_FAILED
                                 : nk_search(prog, state, cache, (const uint8_t*)str, len, 0, &match, &matched);
  nk_encoding_cache_free(cache);
  CHECK_EQ(err, NK_SUCCESS, "%s after %zu: the error", str, shift);
  CHECK(matched, "%s after %zu: a match", str, shift);
  if (!matched) {
    return;
  }
  CHECK_EQ(captures[0], 0, "%s after %zu: the beginning", str, shift);
  CHECK_EQ(captures[1], end, "%s after %zu: the end", str, shift);
  CHECK_EQ(captures[2], begin1, "%s after %zu: the beginning of the group 1", str, shift);
  CHECK_EQ(captures[3], end1, "%s after %zu: the end of the group 1", str, shift);
}

static void check_replayed(const nk_matching_state_t* state, size_t shift) {
  CHECK_EQ(ink_matching_state_memo_visits(state), 2, "after %zu: the visits of the key", shift);
  size_t recorded = 0;
  for (size_t i = 0; i < state->memo.slots_cap; i++) {
    const ink_memo_slot_t* slot = &state->memo.slots[i];
    if (slot->key == SIZE_MAX) {
      continue;
    }
    CHECK_EQ(slot->pos, 1, "after %zu: the position of the key", shift);
    if (CHECK_EQ(slot->count, 1, "after %zu: the groups recorded", shift)) {
      CHECK_EQ(state->memo.values[slot->at] / 4, 1, "after %zu: the group recorded", shift);
      CHECK_EQ(state->memo.values[slot->at + 2], 2, "after %zu: the end of the group recorded", shift);
    }
    recorded++;
  }
  CHECK_EQ(recorded, 1, "after %zu: the keys recorded", shift);
}

static void test_programs_with_other_groups(const void* arg) {
  (void)arg;
  nk_program_t* one = new_program(1);
  nk_program_t* two = new_program(2);
  for (size_t shift = 0; shift < 8; shift++) {
    nk_matching_state_t* state = NULL;
    CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new");
    ink_matching_state_set_memo_mode(state, INK_MEMO_ALWAYS);
    check_search(one, state, "abc", 3, 1, 2, shift);
    for (size_t i = 0; i < shift; i++) {
      check_search(two, state, "bc", 2, 0, 1, shift);
    }
    check_search(two, state, "abc", 3, 1, 2, shift);
    check_replayed(state, shift);
    nk_matching_state_free(state);
  }
  nk_program_free(two);
  nk_program_free(one);
}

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
    bytes + strlen(source),
    &nk_encoding_utf_8,
    nk_pattern_options_default(),
    cache,
    NULL,
    &pattern,
    &prog
  );
  if (CHECK_EQ(err, NK_SUCCESS, "nk_pattern_new of %s", source)) {
    CHECK(prog != NULL, "the program of %s", source);
    nk_pattern_free(pattern);
  }
  nk_encoding_cache_free(cache);
  return prog;
}

static size_t check_match_at(const nk_program_t* prog, nk_matching_state_t* state, const uint8_t* str, size_t len) {
  size_t captures[4];
  nk_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  nk_encoding_cache_t* cache = nk_encoding_cache_new();
  nk_error_t err =
    cache == NULL ? NK_ERR_MEMORY_ALLOCATION_FAILED : nk_match_at(prog, state, cache, str, len, 0, &match, &matched);
  nk_encoding_cache_free(cache);
  CHECK_EQ(err, NK_SUCCESS, "%zu bytes: the error", len);
  if (CHECK(matched, "%zu bytes: a match", len)) {
    CHECK_EQ(captures[0], 0, "%zu bytes: the beginning", len);
    CHECK_EQ(captures[1], len, "%zu bytes: the end", len);
  }
  return ink_matching_state_memo_visits(state);
}

static nk_matching_state_t* new_backtrack_state(void) {
  nk_matching_state_t* state = NULL;
  if (CHECK_EQ(nk_matching_state_new(&state), NK_SUCCESS, "nk_matching_state_new")) {
    ink_matching_state_set_engine(state, INK_ENGINE_BACKTRACK);
    ink_matching_state_set_memo_mode(state, INK_MEMO_ALWAYS);
  }
  return state;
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
  const uint8_t* short_str = str + LONG_LEN - SHORT_LEN;
  nk_matching_state_t* fresh = new_backtrack_state();
  nk_matching_state_t* state = new_backtrack_state();
  if (fresh != NULL && state != NULL) {
    size_t visits = check_match_at(prog, fresh, short_str, SHORT_LEN);
    CHECK(visits > 0, "the visits of the short string");
    CHECK(check_match_at(prog, state, str, LONG_LEN) > 0, "the visits of the long string");
    CHECK(state->memo.stack == NULL, "the stack of the waiting keys after the stop");
    CHECK_EQ(state->memo.stack_cap, 0, "the capacity of the stack after the stop");
    CHECK_EQ(
      check_match_at(prog, state, short_str, SHORT_LEN),
      visits,
      "the visits of the short string after the stop"
    );
  }
  nk_matching_state_free(state);
  nk_matching_state_free(fresh);
  nk_program_free(prog);
}

void engine_memo_register(test_add_fn_t add) {
  add("engine_memo/programs_with_other_groups", test_programs_with_other_groups, NULL);
  add("engine_memo/stack_freed_when_the_memo_table_stops", test_stack_freed_when_the_memo_table_stops, NULL);
}
