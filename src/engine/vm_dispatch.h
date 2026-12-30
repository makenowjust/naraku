#ifndef NARAKU_VM_DISPATCH_H
#define NARAKU_VM_DISPATCH_H

#include <naraku/internal/engine/engine.h>

#define ARG(NAME, OPERAND) ink_insn_slot(pc, INK_ARG_##NAME##_##OPERAND)

#define INSN_UNITS(NAME, name, n, units, k0, k1, k2, s0, s1, s2) UNITS_##NAME = units,
enum { INK_INSNS(INSN_UNITS) };
#undef INSN_UNITS

#if (defined(__GNUC__) || defined(__clang__)) && !defined(NARAKU_VM_SWITCH)
#define VM_THREADED 1
// The addresses of the labels are an extension of GCC and Clang.
#if defined(__clang__)
#pragma clang diagnostic ignored "-Wgnu-label-as-value"
#endif
#pragma GCC diagnostic ignored "-Wpedantic"
#else
#define VM_THREADED 0
#endif

// GCC hoists the beginnings of the instructions into their shared dispatch,
// whose one indirect jump is then predicted badly.
#if defined(__GNUC__) && !defined(__clang__) && __GNUC__ >= 7
#define VM_LOOP_ATTRIBUTES __attribute__((optimize("no-code-hoisting", "no-gcse")))
#else
#define VM_LOOP_ATTRIBUTES
#endif

#if VM_THREADED
#define INSN(NAME) L_##NAME:
#define DISPATCH() goto* labels[ink_insn_op(pc)]
#define VM_BEGIN {
#define VM_END }
#else
#define INSN(NAME) case INK_OP_##NAME:
#define DISPATCH() goto dispatch
#define VM_BEGIN \
  dispatch:      \
  switch (ink_insn_op(pc)) {
#define VM_END \
  default:     \
    goto fail; \
    }
#endif

#define UNLIKELY(cond) (!NARAKU_LIKELY(!(cond)))
#define NEXT()  \
  do {          \
    pc++;       \
    DISPATCH(); \
  } while (0)
#define NEXT_OF(NAME)   \
  do {                  \
    pc += UNITS_##NAME; \
    DISPATCH();         \
  } while (0)

#endif
