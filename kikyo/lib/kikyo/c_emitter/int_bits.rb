# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The C of a set of bits of the C API (`X_set_t`), an integer of C, with the operators of C.
    module IntBits
      include CCode

      private

      def bits_type(ir)
        case ir
        when IR::BitsTest then ir.left.type
        when IR::BitsSize then ir.bits.type
        when IR::Bitwise then nil
        else ir.type
        end
      end

      def int_bits_value(ir)
        c = ir.is_a?(IR::BitsTest) ? ir.left.type.c : c_type(ir.type)
        case ir
        when IR::BitsLit then text("((#{c})#{ir.value})", PRIMARY)
        when IR::BitsBit then text("(#{c})(1u << #{operand(value(ir.index), SHIFT + 1)})", UNARY)
        when IR::BitsOp
          prec = Expressions::BITWISE.fetch(ir.op)
          text("(#{c})(#{operand(value(ir.left), prec)} #{ir.op} #{operand(value(ir.right), prec + 1)})", UNARY)
        when IR::BitsTest
          left = value(ir.left)
          return text("#{operand(left, EQUALITY)} == 0", EQUALITY) if ir.test == :zero

          right = reusable(ir.right, value(ir.right))
          masked = "(#{operand(left, BIT_AND)} & #{operand(right, BIT_AND + 1)})"
          return text("#{masked} == #{operand(right, EQUALITY + 1)}", EQUALITY) if ir.test == :all

          text("#{masked} #{ir.test == :any ? '!=' : '=='} 0", EQUALITY)
        end
      end
    end
  end
end
