# frozen_string_literal: true

module Kikyo
  class Checker
    module OperatorCalls
      INT_BITS_TESTS = %i[anybits? nobits?].freeze

      private

      def operator_call(receiver, name, args, node)
        return negate(receiver, node) if name == :-@
        return bit_length(coerce_int(receiver, node), args, node) if name == :bit_length && int_like?(receiver)
        return bits_call(receiver, name, args, node) if receiver.type.is_a?(Types::Bits)
        return between(receiver, args, node) if name == :between? && receiver.type.is_a?(Types::Int)

        if Operators::ARITH_OPS.include?(name)
          raise error(node, "#{name} takes one value") unless args.size == 1

          return integer_operation(name, receiver, expression(args[0], operand_type(receiver)), node)
        end
        if Operators::BITWISE_OPS.include?(name) || (name == :<< && int_like?(receiver))
          raise error(node, "#{name} takes one value") unless args.size == 1

          return integer_operation(name, receiver, expression(args[0]), node)
        end
        return int_bits_test(name, receiver, args, node) if INT_BITS_TESTS.include?(name) && int_like?(receiver)

        return comparison_call(name, receiver, args, node) if Operators::COMPARE_OPS.include?(name)

        nil
      end

      def comparison_call(name, receiver, args, node)
        raise error(node, "#{name} takes one value") unless args.size == 1

        if %i[== !=].include?(name) && receiver.is_a?(IR::FieldRef) && receiver.type.is_a?(Types::Enum) &&
           args.first.is_a?(Prism::SymbolNode) && !receiver.type.symbols.include?(args.first.unescaped.to_sym)
          return IR::BoolLit.new(name == :!=, node)
        end

        compare(name, receiver, expression(args[0], operand_type(receiver)), node)
      end

      def int_like?(ir) = ir.type.is_a?(Types::Int) || ir.type.is_a?(Types::Literal)

      def int_bits_test(name, receiver, args, node)
        raise error(node, "#{name} takes one value") unless args.size == 1

        bits = integer_operation(:&, receiver, expression(args[0]), node)
        compare(name == :anybits? ? :!= : :==, bits, IR::IntLit.new(0, Types::Literal.new(0), node), node)
      end

      # The type that a symbol operand, or an array literal, takes from the other operand.
      def operand_type(other)
        type = other.type
        return type.inner if type.is_a?(Types::Optional) && type.inner.is_a?(Types::Enum)

        type if type.is_a?(Types::Enum) || type.is_a?(Types::Array)
      end

      def coerce_int(ir, node)
        ir.type.is_a?(Types::Literal) ? int_literal(ir.value, Types::I64, node) : ir
      end

      def unary_not(node)
        raise error(node, '! takes no arguments') if node.arguments

        IR::Not.new(condition(node.receiver), node)
      end

      def negate(operand, node)
        raise error(node, '-@ takes no arguments') if node.arguments
        return IR::IntLit.new(-operand.value, Types::Literal.new(-operand.value), node) if operand.type.is_a?(Types::Literal)
        raise error(node, "- of #{operand.type}") unless operand.type.is_a?(Types::Int)

        operand = coerce(operand, Types::I64, node)
        range = -range_of(operand).end..-range_of(operand).begin
        overflow = !Types::I64.include?(range)
        range = [range.begin, Types::I64.min].max..[range.end, Types::I64.max].min if overflow
        IR::Negate.new(operand, Types::I64, range, overflow, node)
      end

      # An operand that may be negative (a difference) is asserted not to be, as a `u64`.
      def bit_length(operand, args, node)
        raise error(node, 'bit_length takes no arguments') unless args.empty?

        operand = coerce(operand, Types::INTS.fetch(:u64), node) if range_of(operand).begin.negative?
        IR::BitLength.new(operand, operand.type, 0..range_of(operand).end.bit_length, node)
      end
    end
  end
end
