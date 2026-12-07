/**
 * The units of 8 bytes of the instructions (naraku/internal/engine.h): an
 * instruction of three operands takes a second unit, which is not run and
 * which no label points at; an operand of the slot `a` (the label of
 * REPEAT_END) is in 24 bits; the verifier rejects the units that
 * `ink_insn_encode` does not make, and a memo location that is the operand of
 * two instructions.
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
static const ink_bytes_t STRS[] = {{.bytes = A, .len = 1}};

// The memo location of the programs, out of the lookarounds.
static const ink_memo_location_t LOCATIONS[] = {{.dep_begin = 0, .num_deps = 0, .look_end = INK_NO_MEMO}};

// The error of the program of the first `num_insns` units of `insns`, with a
// group, a string and a memo location.
static nk_error_t new_program(const ink_insn_t* insns, size_t num_insns) {
  ink_program_desc_t desc = {
    .insns = insns,
    .num_insns = num_insns,
    .strs = STRS,
    .num_strs = 1,
    .num_captures = 1,
    .memo_locations = LOCATIONS,
    .num_memo_locations = 1,
    .prefilter = {.kind = INK_PREFILTER_NONE, .max_to_end = INK_PREFILTER_NO_BOUND},
  };
  ink_program_t* prog = NULL;
  nk_error_t err = ink_program_new(&nk_encoding_utf_8, &desc, &prog);
  ink_program_free(prog);
  return err;
}

// JUMP_IF_SET_LEVEL (three operands) takes two units, the second with the
// operand `level`; a label at the second unit, other bits in it, and a
// program that ends before it are rejected.
static void test_second_unit(const void* arg) {
  (void)arg;
  uint32_t jump_if_set_level = opcode("jump_if_set_level");
  CHECK_EQ(ink_insn_units(jump_if_set_level), 2u, "the units of JUMP_IF_SET_LEVEL");
  CHECK_EQ(ink_insn_units(opcode("match")), 1u, "the units of MATCH");

  ink_insn_t insns[4];
  const uint32_t operands[] = {1, 5, 2};
  CHECK(ink_insn_encode(jump_if_set_level, operands, &insns[0]), "JUMP_IF_SET_LEVEL");
  CHECK(ink_insn_encode(opcode("match"), operands, &insns[2]), "MATCH");
  CHECK_EQ(insns[1].words[0], 5u, "the operand `level` in the second unit");
  CHECK_EQ(ink_insn_operand(insns, 1), 5u, "the operand `level`");
  CHECK_EQ(ink_insn_operand(insns, 2), 2u, "the operand `target`");
  CHECK_EQ(new_program(insns, 3), NK_SUCCESS, "the program");

  const uint32_t into_second[] = {1, 5, 1};
  CHECK(ink_insn_encode(jump_if_set_level, into_second, &insns[0]), "JUMP_IF_SET_LEVEL to its second unit");
  CHECK_EQ(new_program(insns, 3), NK_ERR_INVALID_PROGRAM, "a label at a second unit");

  CHECK(ink_insn_encode(jump_if_set_level, operands, &insns[0]), "JUMP_IF_SET_LEVEL");
  insns[1].words[1] = 1;
  CHECK_EQ(new_program(insns, 3), NK_ERR_INVALID_PROGRAM, "other bits in the second unit");

  CHECK(ink_insn_encode(jump_if_set_level, operands, &insns[0]), "JUMP_IF_SET_LEVEL");
  CHECK_EQ(new_program(insns, 1), NK_ERR_INVALID_PROGRAM, "a program that ends before the second unit");
}

// An operand of the slot `a` (the label `head` of REPEAT_END) is in 24 bits:
// `ink_insn_encode` does not encode a larger one.
static void test_slot_a(const void* arg) {
  (void)arg;
  ink_insn_t insn;
  const uint32_t largest[] = {0, INK_SLOT_A_MAX};
  CHECK(ink_insn_encode(opcode("repeat_end"), largest, &insn), "the largest operand of the slot `a`");
  CHECK_EQ(ink_insn_operand(&insn, 1), INK_SLOT_A_MAX, "the operand");
  const uint32_t larger[] = {0, INK_SLOT_A_MAX + 1};
  CHECK(!ink_insn_encode(opcode("repeat_end"), larger, &insn), "an operand of the slot `a` over 24 bits");
}

// A memo location is the operand `memo` of one instruction at most.
static void test_memo_operand(const void* arg) {
  (void)arg;
  ink_insn_t insns[3];
  const uint32_t location = 0;
  const uint32_t none = INK_NO_MEMO;
  CHECK(ink_insn_encode(opcode("memo"), &location, &insns[0]), "MEMO");
  CHECK(ink_insn_encode(opcode("memo"), &none, &insns[1]), "MEMO of no location");
  CHECK(ink_insn_encode(opcode("match"), &none, &insns[2]), "MATCH");
  CHECK_EQ(new_program(insns, 3), NK_SUCCESS, "a location of one instruction");
  CHECK(ink_insn_encode(opcode("memo"), &location, &insns[1]), "MEMO");
  CHECK_EQ(new_program(insns, 3), NK_ERR_INVALID_PROGRAM, "a location of two instructions");
}

void engine_insns_register(test_add_fn_t add) {
  add("engine_insns/second_unit", test_second_unit, NULL);
  add("engine_insns/slot_a", test_slot_a, NULL);
  add("engine_insns/memo_operand", test_memo_operand, NULL);
}
