// The functions of the C API of the tests of the enums of the C API with symbols.

#ifndef KIKYO_TEST_FIXTURES_OPCODES_H
#define KIKYO_TEST_FIXTURES_OPCODES_H

#include <naraku/internal/insns.h>

#include <stddef.h>

size_t fx_units(ink_opcode_t op);

ink_opcode_t fx_inverse(ink_opcode_t op);

#endif  // KIKYO_TEST_FIXTURES_OPCODES_H
