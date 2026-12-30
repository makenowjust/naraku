# frozen_string_literal: true

module Naraku
  class Compiler
    # @nodoc
    module Bytecode
      # Writes the instruction at the unit `unit` of `insns`, which has its
      # units.
      #
      # @kikyo no_arena
      #: (Array[Runtime::insn_t] insns, usize unit, Runtime::opcode_t op, u32 a, u32 b, u32 c) -> void
      def self.put_insn(insns, unit, op, a, b, c)
        insns[unit] = { words: [op, 0] }
        insns[unit + 1] = { words: [0, 0] } if Runtime.insn_units(op) == 2
        n = Runtime.insn_num_operands(op)
        put_operand(insns, unit, 0, a) if n.positive?
        put_operand(insns, unit, 1, b) if n > 1
        put_operand(insns, unit, 2, c) if n > 2
      end

      # The operand `i` of the instruction at `unit` is `value`; a value above
      # the slot of 24 bits is of a program that `Pipeline.check_parts` rejects.
      #
      # @kikyo no_arena
      #: (Array[Runtime::insn_t] insns, usize unit, usize i, u32 value) -> void
      def self.put_operand(insns, unit, i, value)
        first = insns[unit][:words][0]
        second = insns[unit][:words][1]
        slot = Runtime.insn_operand_slot(first & 0xFF, i)
        if slot.zero?
          insns[unit] = { words: [(first & 0xFF) | ((value & Runtime::SLOT_A_MAX) << 8), second] }
        elsif slot == 1
          insns[unit] = { words: [first, value] }
        else
          insns[unit + 1] = { words: [value, insns[unit + 1][:words][1]] }
        end
      end

      # @kikyo no_arena
      #: (Array[Runtime::insn_t] insns, usize unit, usize i) -> u32
      def self.operand(insns, unit, i)
        first = insns[unit][:words][0]
        slot = Runtime.insn_operand_slot(first & 0xFF, i)
        return first >> 8 if slot.zero?
        return insns[unit][:words][1] if slot == 1

        insns[unit + 1][:words][0]
      end

      # @kikyo no_arena
      #: (Array[Runtime::insn_t] insns, usize unit) -> u32
      def self.code_at(insns, unit) = insns[unit][:words][0] & 0xFF
    end
  end
end
