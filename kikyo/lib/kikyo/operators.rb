# frozen_string_literal: true

require_relative 'ir'
require_relative 'types'

module Kikyo
  # The checks of the operators for `Expressions`: the arithmetic and the
  # comparisons of integers, the operations of the bits of the integers that
  # are not negative (`| & ^ >>`), and those of the sets of bits of a fixed
  # width (`%a{bits: N}`), which are Integers in Ruby and structs of words in
  # C.
  module Operators
    ARITH_OPS = %i[+ - * / %].freeze
    COMPARE_OPS = %i[< <= > >= == !=].freeze
    # The operations of the bits of integers that are not negative, and of
    # the sets of bits (but `>>`, by a number of bits).
    BITWISE_OPS = %i[| & ^ >>].freeze
    BITS_TESTS = { allbits?: :all, anybits?: :any, nobits?: :none }.freeze

    private

    # Arithmetic. The operands are of a type that has both; the result is of
    # that type if it has all the values the result may take, of `i64` if
    # the operands are of 32 bits or less (where the result is exact),
    # and otherwise of that type, `overflow` (asserted in C, and checked in
    # Ruby).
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
      if %i[/ %].include?(op)
        if lr.begin.negative? || rr.begin.negative? || rr.end <= 0
          raise error(node, "#{op} of the subset is of a value that is not negative by one that is positive")
        end

        # A divisor that may be 0 is asserted not to be.
        if rr.begin.zero?
          right = IR::Divisor.new(right, right.type, 1..rr.end, right.node)
          rr = range_of(right)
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
        # The C asserts that the operands do not overflow, which is simple
        # but of a product of signed integers.
        raise error(node, "* of #{type} that may overflow is out of the subset") if op == :* && type.signed?

        clamped = [range.begin, type.min].max..[range.end, type.max].min
        IR::Arith.new(op, left, right, type, clamped, true, node)
      end
    end

    # A literal operand takes the type of the other operand.
    def expression_literal(ir, other)
      return ir unless ir.type.is_a?(Types::Literal) && other.type.is_a?(Types::Int)

      IR::IntLit.new(ir.value, other.type, ir.node)
    end

    # The type of two integer operands: one that has the values of both.
    def common_type(left, right, node)
      types = [left.type, right.type].grep(Types::Int)
      return types[0] if types.size == 1
      return left.type if types.empty? # both literal (a constant)
      return left.type if left.type == right.type

      a, b = types
      return a if a.include?(b.range)
      return b if b.include?(a.range)
      return Types::I64 if !a.wide? && !b.wide?

      raise error(node, "#{a} and #{b} have no common type")
    end

    # `x.between?(a, b)` of a variable `x`: `a <= x && x <= b` (which reads
    # `x` twice).
    def between(receiver, args, node)
      raise error(node, 'between? takes two values') unless args.size == 2
      raise error(node, 'the receiver of between? is a variable') unless receiver.is_a?(IR::LocalRef)

      low = compare(:<=, expression(args[0], receiver.type), receiver, node)
      IR::Logic.new(:and, low, compare(:<=, receiver, expression(args[1], receiver.type), node), node)
    end

    def compare(op, left, right, node)
      left = expression_literal(left, right)
      right = expression_literal(right, left)
      lt = left.type
      rt = right.type
      if lt.is_a?(Types::Int) || rt.is_a?(Types::Int)
        raise error(node, "#{op} of #{lt} and #{rt}") unless [lt, rt].all?(Types::Int)

        comparable!(left, right, node)
      elsif %i[== !=].include?(op)
        # Two arrays are equal if their elements are, as the keys of a Hash
        # are compared.
        comparable = lt.is_a?(Types::Enum) || lt == Types::BOOL || lt.is_a?(Types::Bits) ||
                     (lt.is_a?(Types::Array) && Types.hashable?(lt))
        raise error(node, "#{op} of #{lt} and #{rt}") unless lt == rt && comparable
      else
        raise error(node, "#{op} of #{lt} and #{rt}")
      end
      IR::Compare.new(op, left, right, node)
    end

    # Two integers are compared in C as they are, or with the casts that
    # `CEmitter#compare_casts` makes; a signed value that may be negative is
    # not compared with an unsigned one of 64 bits.
    def comparable!(left, right, node)
      signed, unsigned = [left, right].partition { it.type.signed? }
      return if signed.empty? || unsigned.empty?
      return unless range_of(signed[0]).begin.negative? && unsigned[0].type.wide?

      raise error(node, "#{signed[0].type} that may be negative is compared with #{unsigned[0].type}")
    end

    # The value of `x += v` (and the other operators) where `x` is `current`.
    def operator_value(current, node)
      op = node.binary_operator
      return bitwise_assign(op, current, node) if BITWISE_OPS.include?(op)
      raise error(node, "the operator #{op}= is out of the subset") unless ARITH_OPS.include?(op)

      coerce(arith(op, current, expression(node.value, current.type), node), current.type, node)
    end

    # `|`, `&`, `^` and `>>` of integers that are not negative: in a type of
    # both (that of the left for `>>`), which has the result. A shift by as
    # many bits as the type has or more is asserted not to be (C does not
    # shift by them).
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
      raise error(node, "#{op} of the subset is of integers that are not negative") if lr.begin.negative? || rr.begin.negative?

      if op == :>>
        type = left.type.is_a?(Types::Int) ? left.type : common_type(left, right, node)
        bits = type.max.bit_length
        range = (lr.begin >> [rr.end, bits].min)..(lr.end >> rr.begin)
        return IR::Bitwise.new(op, coerce(left, type, node), right, type, range, rr.end >= bits, node)
      end

      type = common_type(left, right, node)
      range =
        case op
        when :& then 0..[lr.end, rr.end].min
        else 0..((1 << [lr.end, rr.end].max.bit_length) - 1)
        end
      IR::Bitwise.new(op, coerce(left, type, node), coerce(right, type, node), type, range, false, node)
    end

    # `x |= v` and the other assignments of the operations of bits, of an
    # integer or a set of bits `current`.
    def bitwise_assign(op, current, node)
      if current.type.is_a?(Types::Bits)
        right = value(node.value, op == :>> ? Types::USIZE : current.type)
        return IR::BitsOp.new(op, current, right, node)
      end
      coerce(bitwise(op, current, expression(node.value), node), current.type, node)
    end

    # An integer literal of a set of bits.
    def bits_literal(node, type)
      raise error(node, "#{node.value} is out of #{type}") unless node.value.between?(0, type.max)

      IR::BitsLit.new(node.value, type, node)
    end

    # The number of the bits of a set, `bits.to_s(2).count('1')` (the Ruby
    # has no method of it): `node` is the call of `count`.
    def bits_count(node)
      to_s = node.receiver
      args = node.arguments&.arguments || []
      unless args.size == 1 && args[0].is_a?(Prism::StringNode) && args[0].unescaped == '1' && !node.block
        raise error(node, "count of the bits of a set is bits.to_s(2).count('1')")
      end

      bits = expression(to_s.receiver)
      raise error(node, "to_s(2).count('1') of #{bits.type} (not a set of bits)") unless bits.type.is_a?(Types::Bits)

      IR::BitsSize.new(:count, bits, node)
    end

    # Whether the node is `x.to_s(2)`.
    def binary_digits?(node)
      node.is_a?(Prism::CallNode) && node.name == :to_s && node.receiver && node.arguments&.arguments&.size == 1 &&
        node.arguments.arguments[0].is_a?(Prism::IntegerNode) && node.arguments.arguments[0].value == 2 && !node.block
    end

    # `1 << index` of a set of bits: the bit `index`, below the width of the
    # set (asserted in C, checked in Ruby).
    def bits_bit(node, args, type)
      raise error(node, "<< of #{type} is 1 << index") unless node.receiver.is_a?(Prism::IntegerNode) && node.receiver.value == 1 && args.size == 1

      IR::BitsBit.new(value(args[0], Types::USIZE), type, node)
    end

    # The operations of a set of bits: `|`, `&`, `^` of another set, `>>` of
    # a number of bits, `==`, `!=`, the tests of the bits of another set, and
    # `zero?`.
    def bits_call(bits, name, args, node)
      type = bits.type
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
