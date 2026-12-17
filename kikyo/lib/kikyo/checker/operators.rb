# frozen_string_literal: true

module Kikyo
  class Checker
    module Operators
      ARITH_OPS = %i[+ - * / %].freeze
      COMPARE_OPS = %i[< <= > >= == !=].freeze
      BITWISE_OPS = %i[| & ^ >>].freeze
      BITS_TESTS = { allbits?: :all, anybits?: :any, nobits?: :none }.freeze

      private

      # The result is of the type of the operands if it has its range, of `i64` if the operands are of 32 bits or
      # less, and otherwise of that type, with `overflow`.
      def arith(op, left, right, node)
        left = expression_literal(left, right)
        right = expression_literal(right, left)
        [left, right].each do |operand|
          raise error(node, "#{op} of #{operand.type}") unless operand.type.is_a?(Types::Int) || operand.type.is_a?(Types::Literal)
        end
        if left.type.is_a?(Types::Literal) && right.type.is_a?(Types::Literal)
          value = left.value.public_send(op, right.value)
          return IR::IntLit.new(value, Types::Literal.new(value), node)
        end

        lr = range_of(left)
        rr = range_of(right)
        # Arithmetic right shifts round down, as Ruby integer division does.
        if op == :/ && lr.begin.negative? && right.is_a?(IR::IntLit) && rr.begin.positive? &&
           rr.begin.nobits?(rr.begin - 1) && rr.begin.bit_length <= 64
          shift = IR::IntLit.new(rr.begin.bit_length - 1, Types::INTS.fetch(:u32), node)
          return bitwise(:>>, left, shift, node)
        end
        if %i[/ %].include?(op)
          raise error(node, "#{op} requires a positive divisor") if rr.begin.negative? || rr.end <= 0

          # A divisor that may be 0 is asserted not to be.
          if rr.begin.zero?
            right = IR::Divisor.new(right, right.type, 1..rr.end, right.node)
            rr = range_of(right)
          end
          if lr.begin.negative?
            if op == :%
              type = rr.end <= Types::I64.max ? Types::I64 : Types::INTS.fetch(:u64)
              return IR::Modulo.new(left, right, type, 0..(rr.end - 1), node)
            end
            raise error(node, 'signed division requires i64 operands') unless Types::I64.include?(lr) && Types::I64.include?(rr)

            high = lr.end / (lr.end.negative? ? rr.end : rr.begin)
            return IR::FloorDiv.new(left, right, Types::I64, (lr.begin / rr.begin)..high, node)
          end
        end

        range =
          case op
          when :+ then (lr.begin + rr.begin)..(lr.end + rr.end)
          when :- then (lr.begin - rr.end)..(lr.end - rr.begin)
          when :* then [lr.begin * rr.begin, lr.begin * rr.end, lr.end * rr.begin, lr.end * rr.end].minmax.then { it[0]..it[1] }
          when :/ then (lr.begin / rr.end)..(lr.end / rr.begin)
          when :% then 0..(rr.end - 1)
          end
        type = common_type(left, right, node)
        if type.include?(range)
          IR::Arith.new(op, left, right, type, range, false, node)
        elsif !type.wide? && Types::I64.include?(range)
          IR::Arith.new(op, left, right, Types::I64, range, false, node)
        else
          # Division by a nonnegative factor safely bounds both ends of a signed product.
          raise error(node, "* of #{type} that may overflow is out of the subset") if op == :* && type.signed? && rr.begin.negative?

          clamped = [range.begin, type.min].max..[range.end, type.max].min
          IR::Arith.new(op, left, right, type, clamped, true, node)
        end
      end

      # A literal operand takes the type of the other operand.
      def expression_literal(ir, other)
        return ir unless ir.type.is_a?(Types::Literal) && other.type.is_a?(Types::Int)

        IR::IntLit.new(ir.value, other.type, ir.node)
      end

      def common_type(left, right, node) = common_of_types(left.type, right.type, node)

      def common_of_types(left, right, node)
        types = [left, right].grep(Types::Int)
        return types[0] if types.size == 1
        return left if types.empty? # both literal (a constant)
        return left if left == right

        a, b = types
        return a if a.include?(b.range)
        return b if b.include?(a.range)
        return Types::I64 if !a.wide? && !b.wide?

        raise error(node, "#{a} and #{b} have no common type")
      end

      def items(node)
        raise error(node, 'an array literal of any?, all? or none? has values') if node.elements.empty?
        raise error(node, 'a splat is out of the subset') if node.elements.any?(Prism::SplatNode)

        values = node.elements.map { expression(it) }
        raise error(node, 'an array literal of any?, all? or none? is of integers') unless values.all? { int_like?(it) }

        type = values.map(&:type).reduce { |left, right| common_of_types(left, right, node) }
        type = Types::I64 if type.is_a?(Types::Literal)
        IR::Items.new(Types::Array.new(type), values.map { coerce(it, type, node) }, node)
      end

      # The receiver is a variable, as `a <= x && x <= b` reads `x` twice.
      def between(receiver, args, node)
        raise error(node, 'between? takes two values') unless args.size == 2
        raise error(node, 'the receiver of between? is a variable') unless receiver.is_a?(IR::LocalRef)

        low = compare(:<=, expression(args[0], receiver.type), receiver, node)
        IR::Logic.new(:and, low, compare(:<=, receiver, expression(args[1], receiver.type), node), node)
      end

      def compare(op, left, right, node)
        left = comparison_literal(left, right, node)
        right = comparison_literal(right, left, node)
        lt = left.type
        rt = right.type
        if %i[== !=].include?(op) && lt.is_a?(Types::Int) && rt.is_a?(Types::Optional) && rt.inner.is_a?(Types::Int) &&
           [left, right].all? { it.is_a?(IR::FieldRef) || it.is_a?(IR::LocalRef) }
          equal = IR::Logic.new(:and, IR::Present.new(right, node), compare(:==, left, IR::Unwrap.new(right, node), node), node)
          return op == :== ? equal : IR::Not.new(equal, node)
        end
        return IR::Compare.new(op, left, right, node) if %i[== !=].include?(op) && lt.is_a?(Types::Optional) && lt.widened? && rt == lt.inner
        return IR::Compare.new(op, left, right, node) if %i[== !=].include?(op) && lt.is_a?(Types::Optional) && lt.inner == rt && rt.is_a?(Types::Enum)
        return IR::Compare.new(op, left, right, node) if %i[== !=].include?(op) && rt.is_a?(Types::Optional) && rt.inner == lt && lt.is_a?(Types::Enum)

        if lt.is_a?(Types::Int) || rt.is_a?(Types::Int)
          raise error(node, "#{op} of #{lt} and #{rt}") unless [lt, rt].all?(Types::Int)

          comparable!(left, right, node)
        elsif %i[== !=].include?(op)
          comparable = lt.is_a?(Types::Enum) || lt == Types::BOOL || lt.is_a?(Types::Bits) ||
                       (lt.is_a?(Types::Array) && Types.hashable?(lt))
          raise error(node, "#{op} of #{lt} and #{rt}") unless lt == rt && comparable
        else
          raise error(node, "#{op} of #{lt} and #{rt}")
        end
        IR::Compare.new(op, left, right, node)
      end

      def comparison_literal(ir, other, node)
        return ir unless ir.type.is_a?(Types::Literal) && other.type.is_a?(Types::Int)

        type = other.type
        type = Types.int_for(ir.range, Types::INTS.values_at(:i32, :u32, :i64, :u64)) unless type.include?(ir.range)
        raise error(node, "integer literal #{ir.value} is out of range") unless type

        IR::IntLit.new(ir.value, type, ir.node)
      end

      def comparable!(left, right, node)
        signed, unsigned = [left, right].partition { it.type.signed? }
        return if signed.empty? || unsigned.empty?
        raise error(node, 'i64 and u64 have no common type') if signed[0].type == Types::I64 && unsigned[0].type == Types::INTS[:u64]
        return unless range_of(signed[0]).begin.negative? && unsigned[0].type.wide?

        raise error(node, "#{signed[0].type} that may be negative is compared with #{unsigned[0].type}")
      end

      def operator_value(current, node)
        op = node.binary_operator
        return bitwise_assign(op, current, node) if BITWISE_OPS.include?(op)
        return coerce(bitwise(op, current, expression(node.value), node), current.type, node) if op == :<< && current.type.is_a?(Types::Int)
        raise error(node, "the operator #{op}= is out of the subset") unless ARITH_OPS.include?(op)

        coerce(arith(op, current, expression(node.value, current.type), node), current.type, node)
      end

      # A shift by the width of the type or more is asserted not to be, as C does not define it.
      def bitwise(op, left, right, node)
        left = expression_literal(left, right)
        right = expression_literal(right, left)
        [left, right].each do |operand|
          raise error(node, "#{op} of #{operand.type}") unless operand.type.is_a?(Types::Int) || operand.type.is_a?(Types::Literal)
        end
        if left.type.is_a?(Types::Literal) && right.type.is_a?(Types::Literal)
          value = left.value.public_send(op, right.value)
          return IR::IntLit.new(value, Types::Literal.new(value), node)
        end

        lr = range_of(left)
        rr = range_of(right)
        if lr.begin.negative? && rr.begin >= 0 && op == :>> && rr.end < 64
          return IR::Bitwise.new(op, left, right, Types::I64, (lr.begin >> rr.begin)..([lr.end, 0].max >> rr.begin), false, node)
        end

        if op == :<< && left.type.is_a?(Types::Int) && left.type.signed? && rr.begin >= 0 && rr.end < 63
          range = ([lr.begin, 0].min << rr.end)..([lr.end, 0].max << rr.end)
          return IR::Bitwise.new(op, left, right, Types::I64, range, false, node) if Types::I64.include?(range)
        end
        if lr.begin.negative? || rr.begin.negative?
          if %i[^ |].include?(op) && Types::I64.include?(lr) && Types::I64.include?(rr)
            return IR::Bitwise.new(op, left, right, Types::I64, Types::I64.range, false, node)
          end

          # A nonnegative mask bounds the result even when the other input is signed.
          raise error(node, "#{op} of the subset is of integers that are not negative") unless op == :& && (lr.begin >= 0 || rr.begin >= 0)

          mask = lr.begin.negative? ? rr : lr
          type = mask.end > Types::I64.max ? Types::INTS.fetch(:u64) : Types::I64
          return IR::Bitwise.new(op, left, right, type, 0..mask.end, false, node)
        end

        if op == :>>
          type = left.type.is_a?(Types::Int) ? left.type : common_type(left, right, node)
          bits = type.max.bit_length
          range = (lr.begin >> [rr.end, bits].min)..(lr.end >> rr.begin)
          return IR::Bitwise.new(op, coerce(left, type, node), right, type, range, rr.end >= bits, node)
        end
        return shift_left(left, right, lr, rr, node) if op == :<<

        type = common_type(left, right, node)
        range =
          case op
          when :& then 0..[lr.end, rr.end].min
          else 0..((1 << [lr.end, rr.end].max.bit_length) - 1)
          end
        IR::Bitwise.new(op, coerce(left, type, node), coerce(right, type, node), type, range, false, node)
      end

      # The C asserts that the shift is less than the width of the type and that
      # no bit is shifted out, unless the ranges show it.
      def shift_left(left, right, lr, rr, node)
        type = left.type.is_a?(Types::Int) ? left.type : common_type(left, right, node)
        bits = type.max.bit_length
        raise error(node, "<< of #{type}, a signed type") if type.signed?

        range = (lr.begin << [rr.begin, bits].min)..(lr.end << [rr.end, bits].min)
        check = rr.end >= bits || !type.include?(range)
        range = [range.begin, type.max].min..[range.end, type.max].min
        IR::Bitwise.new(:<<, coerce(left, type, node), right, type, range, check, node)
      end

      def bitwise_assign(op, current, node)
        if current.type.is_a?(Types::Bits)
          raise error(node, ">>= of #{current.type}, a set of the C API") if current.type.int && op == :>>

          right = value(node.value, op == :>> ? Types::USIZE : current.type)
          return IR::BitsOp.new(op, current, right, node)
        end
        coerce(bitwise(op, current, expression(node.value), node), current.type, node)
      end

      def bits_literal(node, type)
        raise error(node, "#{node.value} is out of #{type}") unless node.value.between?(0, type.max)

        IR::BitsLit.new(node.value, type, node)
      end

      # `bits.to_s(2).count('1')`, as Ruby has no popcount method.
      def bits_count(node)
        to_s = node.receiver
        args = node.arguments&.arguments || []
        unless args.size == 1 && args[0].is_a?(Prism::StringNode) && args[0].unescaped == '1' && !node.block
          raise error(node, "count of the bits of a set is bits.to_s(2).count('1')")
        end

        bits = expression(to_s.receiver)
        raise error(node, "to_s(2).count('1') of #{bits.type} (not a set of bits)") unless bits.type.is_a?(Types::Bits)
        raise error(node, "to_s(2).count('1') of #{bits.type}, a set of the C API") if bits.type.int

        IR::BitsSize.new(:count, bits, node)
      end

      def binary_digits?(node)
        node.is_a?(Prism::CallNode) && node.name == :to_s && node.receiver && node.arguments&.arguments&.size == 1 &&
          node.arguments.arguments[0].is_a?(Prism::IntegerNode) && node.arguments.arguments[0].value == 2 && !node.block
      end

      def bits_bit(node, args, type)
        raise error(node, "<< of #{type} is 1 << index") unless node.receiver.is_a?(Prism::IntegerNode) && node.receiver.value == 1 && args.size == 1

        IR::BitsBit.new(value(args[0], Types::USIZE), type, node)
      end

      def bits_call(bits, name, args, node)
        type = bits.type
        raise error(node, "#{name} of #{type}, a set of the C API") if type.int && %i[bit_length >>].include?(name)

        if %i[zero? bit_length].include?(name)
          raise error(node, "#{name} takes no arguments") unless args.empty?

          return name == :zero? ? IR::BitsTest.new(:zero, bits, nil, node) : IR::BitsSize.new(:bit_length, bits, node)
        end
        raise error(node, "#{name} takes one value") unless args.size == 1

        case name
        when :|, :&, :^ then IR::BitsOp.new(name, bits, value(args[0], type), node)
        when :>> then IR::BitsOp.new(name, bits, value(args[0], Types::USIZE), node)
        when :==, :!= then IR::Compare.new(name, bits, value(args[0], type), node)
        else
          test = BITS_TESTS[name] or raise error(node, "a method of #{type} out of the subset: #{name}")
          IR::BitsTest.new(test, bits, value(args[0], type), node)
        end
      end
    end
  end
end
