/**
 * The memo table of the matchings (src/engine/memo.c) by a matching state that
 * programs with different numbers of groups use in turn: the records of the
 * groups set in a positive lookaround are those of each program.
 */

#include "test_support.h"

#include <naraku/error.h>
#include <naraku/internal/engine.h>

#include <string.h>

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

static const uint8_t A[] = "a";
static const uint8_t B[] = "b";
static const uint8_t BC[] = "bc";
static const ink_bytes_t STRS[] = {{.bytes = A, .len = 1}, {.bytes = B, .len = 1}, {.bytes = BC, .len = 2}};

// The program of `\A(?:|a)(?=(a?b))bc` with `num_captures` groups (those
// after the group 1 are not in it), whose memo location is after `a?` in the
// lookahead (its record has the group 1, which ends there from where it was
// entered before the location).
static ink_program_t* new_program(size_t num_captures) {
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
  // The memo location of MEMO, its operand.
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
    .prefilter = {.kind = INK_PREFILTER_NONE, .max_to_end = INK_PREFILTER_NO_BOUND},
  };
  ink_program_t* prog = NULL;
  nk_error_t err = ink_program_new(&nk_encoding_utf_8, &desc, &prog);
  CHECK_EQ(err, NK_SUCCESS, "ink_program_new of %zu groups", num_captures);
  return prog;
}

// Searches `str` by `prog` with `state`, which matches from 0 to `end` with
// the group 1 from `begin1` to `end1`.
static void check_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const char* str,
  size_t end,
  size_t begin1,
  size_t end1,
  size_t shift
) {
  size_t captures[6];
  ink_match_t match = {.captures = captures, .tried_at = 0};
  bool matched = false;
  size_t len = strlen(str);
  nk_error_t err = ink_search(prog, state, (const uint8_t*)str, len, 0, 0, &match, &matched);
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

// A program with one group, then one with two by the same state. The scratch
// of the memo table that collects the groups set in a lookaround is laid out
// by the number of the groups: the list of the groups of the first program
// is where the second marks the groups entered after the key, by a stamp
// that each end of a lookaround raises. The searches of "bc" by the second
// program (one end of a lookaround each) shift the stamp of the search of
// "abc", which records the key after `a?` at 1 from the lookahead from 0, and
// replays it in the lookahead from 1: the group 1 begins where it was
// entered there, whatever the stamp, and not where it was entered in the
// lookahead from 0.
static void test_programs_with_other_groups(const void* arg) {
  (void)arg;
  ink_program_t* one = new_program(1);
  ink_program_t* two = new_program(2);
  for (size_t shift = 0; shift < 8; shift++) {
    ink_matching_state_t* state = NULL;
    CHECK_EQ(ink_matching_state_new(&state), NK_SUCCESS, "ink_matching_state_new");
    ink_matching_state_set_memo_mode(state, INK_MEMO_ALWAYS);
    check_search(one, state, "abc", 3, 1, 2, shift);
    for (size_t i = 0; i < shift; i++) {
      check_search(two, state, "bc", 2, 0, 1, shift);
    }
    check_search(two, state, "abc", 3, 1, 2, shift);
    ink_matching_state_free(state);
  }
  ink_program_free(two);
  ink_program_free(one);
}

void engine_memo_register(test_add_fn_t add) {
  add("engine_memo/programs_with_other_groups", test_programs_with_other_groups, NULL);
}
