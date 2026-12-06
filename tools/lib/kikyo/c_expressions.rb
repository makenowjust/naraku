# frozen_string_literal: true

require_relative 'c_code'
require_relative 'ir'

module Kikyo
  # The C of the expressions for `CEmitter`. An expression that needs
  # statements before it (a call that may fail, a loop of `any?`, a case) is
  # made into a temporary variable before the statement that uses it.
  #
  # An operation or a conversion of integers whose value `Checker` cannot
  # prove in its type has the assertion that it is (`INK_ASSERT` of
  # naraku/internal/assertions.h) before the statement, which the builds of
  # the tests check; it reads the operands again, which have no effects (an
  # operand that calls a method is kept in a temporary variable first).
  module CExpressions
    include CCode

    # The macros of the bounds of the C types of the integers.
    BOUNDS = {
      'uint8_t' => %w[0 UINT8_MAX], 'uint16_t' => %w[0 UINT16_MAX], 'uint32_t' => %w[0 UINT32_MAX],
      'uint64_t' => %w[0 UINT64_MAX], 'int32_t' => %w[INT32_MIN INT32_MAX], 'int64_t' => %w[INT64_MIN INT64_MAX],
      'size_t' => %w[0 SIZE_MAX]
    }.freeze

    # The columns that a conditional expression leaves on its line for the
    # assignment of its value.
    CHOICE_ROOM = 20

    # The functions of the operations of the sets of bits.
    BITS_FUNCTIONS = { :| => :or, :& => :and, :^ => :xor, :>> => :shift_right }.freeze

    # The C operators of the operations of the bits of integers, and their
    # precedences.
    BITWISE = { :| => BIT_OR, :& => BIT_AND, :^ => BIT_XOR, :>> => SHIFT }.freeze

    # The C of a set of bits: a struct of its words, from the bit 0.
    def self.bits_literal(type, value)
      return "(#{type.c}){{0}}" if value.zero?

      words = Array.new(type.words) do |i|
        word = (value >> (64 * i)) & ((1 << 64) - 1)
        if word.zero? then '0'
        elsif word == (1 << 64) - 1 then 'UINT64_MAX'
        elsif word <= 0xFFFF_FFFF then format('0x%X', word)
        else format('UINT64_C(0x%X)', word)
        end
      end
      "(#{type.c}){{#{words.join(', ')}}}"
    end

    private

    # A value of another type: asserted to be of it if it may not be, and
    # cast if C needs a cast.
    def convert(ir)
      inner = value(ir.value)
      if ir.check
        inner = reusable(ir.value, inner)
        assert_in(range_of(ir.value), inner, ir.type)
      end
      ir.cast ? text("(#{ir.type.c})#{operand(inner, UNARY)}", UNARY) : inner
    end

    # An operation of the bits of integers, or of a set of bits: a call of
    # its function of the header (`CBits`).
    def bits_value(ir)
      case ir
      when IR::Bitwise then bitwise(ir)
      when IR::BitsLit then text(CExpressions.bits_literal(ir.type, ir.value))
      when IR::BitsBit then Call.new(bits_fn(ir.type, :bit), [value(ir.index)])
      when IR::BitsOp then Call.new(bits_fn(ir.type, BITS_FUNCTIONS.fetch(ir.op)), [value(ir.left), value(ir.right)])
      when IR::BitsTest
        Call.new(bits_fn(ir.left.type, :"#{ir.test}_bits"), [value(ir.left), *(ir.right ? [value(ir.right)] : [])])
      when IR::BitsSize then Call.new(bits_fn(ir.bits.type, ir.which), [value(ir.bits)])
      end
    end

    # `|`, `&`, `^` and `>>` of integers: a shift by fewer bits than those of
    # the type is asserted (if it may be by more). The operands that are
    # operations are in parentheses (as clang wants them).
    def bitwise(ir)
      left = value(ir.left)
      right = value(ir.right)
      if ir.check
        right = reusable(ir.right, right)
        assert_line("#{operand(right, RELATIONAL + 1)} < #{ir.type.max.bit_length}")
      end
      text("#{operand(left, UNARY)} #{ir.op} #{operand(right, UNARY)}", BITWISE.fetch(ir.op))
    end

    # The C of an expression. A call that may fail (or an expression that
    # needs a loop) is made before the statement, into a temporary variable.
    def value(ir)
      case ir
      when IR::IntLit then text(int_text(ir))
      when IR::BoolLit then text(ir.value.to_s)
      when IR::EnumLit then text(ir.type.constant(ir.symbol))
      when IR::ConstRef then text(ir.const.c)
      when IR::ErrorCodeRef then text("NK_ERR_#{ir.name}")
      when IR::LocalRef then text(ir.local.c_name)
      when IR::FieldRef then text("self->#{ir.field.name}")
      when IR::Element then element(ir)
      when IR::ArraySize then text("#{operand(value(ir.array), PRIMARY)}->len")
      when IR::ArrayEmpty then text("#{operand(value(ir.array), PRIMARY)}->len == 0", EQUALITY)
      when IR::Member then text("#{operand(value(ir.base), PRIMARY)}.#{ir.field}")
      when IR::InstanceField then text("#{operand(value(ir.instance), PRIMARY)}->#{ir.field.name}")
      when IR::Arith then arith(ir)
      when IR::Compare then compare(ir)
      when IR::Logic then logic(ir)
      when IR::Not then negate(ir.operand)
      when IR::Convert then convert(ir)
      when IR::Divisor
        inner = reusable(ir.value, value(ir.value))
        assert_line("#{operand(inner, EQUALITY + 1)} != 0")
        inner
      when IR::Negate then negate_int(ir)
      when IR::BsearchIndex then bsearch_index(ir)
      when IR::Choice then choice(ir)
      when IR::MinMax, IR::BitLength then int_function(ir)
      when IR::IntTest then int_test(ir)
      when IR::Contains then Call.new(array_fn(ir.array.type, :include), [value(ir.array), value(ir.value)])
      when IR::Compose then compose(ir)
      when IR::Call
        return hoist(ir) if ir.callee.fallible

        args = []
        args << (ir.receiver ? value(ir.receiver) : text('self')) if ir.callee.instance? && ir.callee.uses_self
        args.concat(ir.args.map { value(it) })
        Call.new(ir.callee.c_name, args)
      when IR::NewArray, IR::FilledArray, IR::DupArray, IR::CaseValue, IR::Quantified, IR::Concat, IR::SortedCopy,
           IR::ArrayLiteral, IR::NewMap, IR::MapCache, IR::Uniq, IR::Flatten, IR::Slice, IR::NewInstance
        hoist(ir)
      when IR::Bitwise, IR::BitsLit, IR::BitsBit, IR::BitsOp, IR::BitsTest, IR::BitsSize then bits_value(ir)
      when IR::MapHas then Call.new(array_fn(ir.map.type, :include), [value(ir.map), value(ir.key)])
      when IR::With then with(ir)
      when IR::ByteSize then text("#{operand(value(ir.string), PRIMARY)}->len")
      when IR::GetByte then text("#{operand(value(ir.string), PRIMARY)}->items[#{value(ir.index).flat}]")
      when IR::PushValue then push_value(ir)
      when IR::ArrayMax then Call.new(array_fn(ir.array.type, :max), [nonempty(ir.array)])
      when IR::Pop then pop(ir)
      when IR::NilLit then text(Types.c_nil(ir.type))
      when IR::Some then some(ir)
      when IR::Present then present(ir.value, true)
      when IR::Unwrap then unwrap(ir)
      when IR::Narrowed then value(ir.value)
      when IR::Variant then text("#{operand(value(ir.value), PRIMARY)}.as.#{ir.value.type.member_of(ir.record)}")
      when IR::IsA then tag_test(ir, '==')
      when IR::Tag then text("#{operand(value(ir.value), PRIMARY)}.tag")
      when IR::ExceptionCode then value(ir.exception)
      else raise "unknown expression #{ir.class}"
      end
    end

    # `record.with(name: value)`: a struct of the values of the names, and of
    # the others of the record, which is read again for each (kept in a
    # temporary variable first if it is not a variable).
    def with(ir)
      base = stable(value(ir.base), ir.base.type, 'base')
      values = ir.values.to_h
      fields = ir.type.fields.map do |field|
        [field, values.key?(field) ? value(values[field]) : text("#{operand(base, PRIMARY)}.#{field}")]
      end
      Braced.new(ir.type.c, fields)
    end

    # `array << value` as a value: the array, after the value is pushed.
    def push_value(ir)
      array = stable(value(ir.array), ir.array.type, 'array')
      call_checked(Call.new(array_fn(ir.array.type, :push), [text('compiler'), array, value(ir.value)]))
      array
    end

    # An array to be read more than once, asserted not to be empty: its C as
    # an operand of `->`.
    def nonempty(array_ir)
      array = stable(value(array_ir), array_ir.type, 'array')
      assert_line("#{operand(array, PRIMARY)}->len > 0")
      text(operand(array, PRIMARY))
    end

    # `array.pop`: the last item, kept in a temporary variable, and the array
    # made shorter.
    def pop(ir)
      array = nonempty(ir.array).flat
      name = temp_name('last')
      @out.line("#{Types.c_value(ir.type)} #{name} = #{array}->items[#{array}->len - 1];")
      @out.line("#{array}->len--;")
      text(name)
    end

    # A value of `T` as one of `T?`: in a struct with `present` for a tuple or
    # a Struct, and otherwise as it is (a `usize` asserted not to be
    # `SIZE_MAX`, which is `nil`).
    def some(ir)
      inner = value(ir.value)
      return Braced.new(ir.type.c, [[:present, text('true')], [:value, inner]]) if ir.type.boxed?

      if ir.check
        inner = reusable(ir.value, inner)
        assert_line("#{operand(inner, EQUALITY + 1)} != #{Types.c_nil(ir.type)}")
      end
      inner
    end

    # A value of `T?` known not to be `nil`, as one of `T`: the value of its
    # struct, or an integer of 64 bits cast back to `T`.
    def unwrap(ir)
      inner = value(ir.value)
      optional = ir.value.type
      if optional.boxed? then text("#{operand(inner, PRIMARY)}.value")
      elsif optional.widened? then text("(#{optional.inner.c})#{operand(inner, UNARY)}", UNARY)
      else inner
      end
    end

    # Whether a value of a union is of the class (`==`), or is not (`!=`).
    def tag_test(ir, op)
      union = ir.value.type.is_a?(Types::Optional) ? ir.value.type.inner : ir.value.type
      text("#{operand(value(ir.value), PRIMARY)}.tag #{op} #{union.tag.constant(union.symbol_of(ir.record))}", EQUALITY)
    end

    # Whether a value of `T?` is not `nil` (`present`), or is (not `present`).
    def present(ir, present)
      c = operand(value(ir), PRIMARY)
      type = ir.type
      op = present ? '!=' : '=='
      case type.inner
      when Types::Int, *Types::POINTERS then text("#{operand(value(ir), EQUALITY)} #{op} #{Types.c_nil(type)}", EQUALITY)
      when Types::Union then text("#{c}.tag #{op} #{type.inner.tag.constant(:none)}", EQUALITY)
      else present ? text("#{c}.present") : text("!#{c}.present", UNARY)
      end
    end

    # An expression to be read more than once: itself if it is a variable or
    # a member of one, else kept in a temporary variable first.
    def stable(expr, type, base)
      return expr if expr.flat.match?(/\A[a-z_][a-z0-9_]*(?:(?:->|\.)[a-z_][a-z0-9_]*)*\z/)

      name = temp_name(base)
      @out.statement("#{Types.c_value(type)} #{name} = ", expr, ';')
      text(name)
    end

    # `map[key] ||= value` into `lvalue` (nil for none): the value of the key
    # if the map has it, otherwise the value, set for the key.
    def cache_into(lvalue, ir)
      map = stable(value(ir.map), ir.map.type, 'map')
      key = stable(value(ir.key), ir.key.type, 'key')
      index = temp_name('index')
      @out.statement("size_t #{index} = ", Call.new(array_fn(ir.map.type, :index), [map, key]), ';')
      len = "#{operand(map, PRIMARY)}->len"
      if lvalue
        @out.line("if (#{index} < #{len}) {")
        @out.indented { @out.line("#{lvalue} = #{operand(map, PRIMARY)}->entries[#{index}].value;") }
        @out.line('} else {')
      else
        @out.line("if (#{index} == #{len}) {")
      end
      @out.indented do
        if lvalue
          into(lvalue, ir.value)
          result = text(lvalue)
        else
          result = value(ir.value)
        end
        call_checked(Call.new(array_fn(ir.map.type, :put), [text('compiler'), map, key, result]))
      end
      @out.line('}')
    end

    # An array literal of values into `lvalue`: a new array, with each value
    # pushed to it.
    def array_literal_into(lvalue, ir)
      call_checked(Call.new(array_fn(ir.type, :new), [text('compiler'), text(address_of(lvalue))]))
      ir.elements.each do |item|
        item_c = value(item)
        call_checked(Call.new(array_fn(ir.type, :push), [text('compiler'), text(lvalue), item_c]))
      end
    end

    def int_text(ir)
      slice = ir.node.is_a?(Prism::IntegerNode) ? ir.node.slice.delete('_') : ir.value.to_s
      slice = ir.value.to_s unless slice.match?(/\A(?:0x[0-9a-fA-F]+|\d+)\z/i) && Integer(slice) == ir.value
      slice
    end

    def element(ir)
      array = operand(value(ir.array), PRIMARY)
      case ir.which
      when :index then text("#{array}->items[#{value(ir.index).flat}]")
      when :first then text("#{array}->items[0]")
      when :last then text("#{array}->items[#{array}->len - 1]")
      end
    end

    def arith(ir)
      left = value(ir.left)
      right = value(ir.right)
      if ir.overflow
        left = reusable(ir.left, left)
        right = reusable(ir.right, right)
        overflow_asserts(ir, left, right)
      end
      arith_text(ir, left, right)
    end

    # The C of the operation `ir` on the C of its operands.
    def arith_text(ir, left, right)
      prec = %i[* / %].include?(ir.op) ? MULTIPLICATIVE : ADDITIVE
      if ir.type == Types::I64 && [ir.left, ir.right].none? { c_int(it) == Types::I64 }
        if ir.left.is_a?(IR::IntLit)
          right = text("(int64_t)#{operand(right, UNARY)}", UNARY)
        else
          left = text("(int64_t)#{operand(left, UNARY)}", UNARY)
        end
      end
      text("#{operand(left, prec)} #{ir.op} #{operand(right, prec + 1)}", prec)
    end

    # Assertions.

    def assert_line(cond) = @out.statement('', Call.new('INK_ASSERT', [text(cond)]), ';')

    # The C of a bound of the C type of `type` (`:min` or `:max`).
    def bound(type, which) = BOUNDS.fetch(type.c)[which == :min ? 0 : 1]

    # Asserts that the value `c` (whose values may be those of `range`) is in
    # `type`.
    def assert_in(range, c, type)
      assert_line("#{operand(c, RELATIONAL + 1)} >= #{bound(type, :min)}") if range.begin < type.min
      assert_line("#{operand(c, RELATIONAL + 1)} <= #{bound(type, :max)}") if range.end > type.max
    end

    # Asserts that the operation `ir` on `left` and `right` (the C of its
    # operands) does not overflow its type, on each side that it may: by a
    # condition on the operands that cannot overflow.
    def overflow_asserts(ir, left, right)
      type = ir.type
      lr = range_of(ir.left)
      rr = range_of(ir.right)
      max = bound(type, :max)
      min = bound(type, :min)
      l = operand(left, RELATIONAL + 1)
      r = operand(right, RELATIONAL + 1)
      l_add = operand(left, ADDITIVE + 1)
      r_add = operand(right, ADDITIVE + 1)
      case ir.op
      when :+
        if lr.end + rr.end > type.max
          assert_line(
            if rr.begin >= 0 then "#{l} <= #{max} - #{r_add}"
            elsif lr.begin >= 0 then "#{r} <= #{max} - #{l_add}"
            else "#{r} <= 0 || #{l} <= #{max} - #{r_add}"
            end
          )
        end
        if lr.begin + rr.begin < type.min
          assert_line(
            if rr.end <= 0 then "#{l} >= #{min} - #{r_add}"
            elsif lr.end <= 0 then "#{r} >= #{min} - #{l_add}"
            else "#{r} >= 0 || #{l} >= #{min} - #{r_add}"
            end
          )
        end
      when :-
        if lr.begin - rr.end < type.min
          assert_line(
            if !type.signed? then "#{l} >= #{r}"
            elsif rr.begin >= 0 then "#{l} >= #{min} + #{r_add}"
            else "#{r} <= 0 || #{l} >= #{min} + #{r_add}"
            end
          )
        end
        if lr.end - rr.begin > type.max
          assert_line(rr.end <= 0 ? "#{l} <= #{max} + #{r_add}" : "#{r} >= 0 || #{l} <= #{max} + #{r_add}")
        end
      when :*
        # Of unsigned integers (`Checker` does not let a product of signed
        # ones overflow).
        mul_r = operand(right, MULTIPLICATIVE + 1)
        mul_l = operand(left, MULTIPLICATIVE + 1)
        assert_line(
          if ir.right.is_a?(IR::IntLit) then "#{l} <= #{max} / #{mul_r}"
          elsif ir.left.is_a?(IR::IntLit) then "#{r} <= #{max} / #{mul_l}"
          else "#{r} == 0 || #{l} <= #{max} / #{mul_r}"
          end
        )
      end
    end

    # The C of the value `ir` (`c`) that can be read again in an assertion: a
    # temporary variable if it calls a method, which may have effects.
    def reusable(ir, c)
      calls = false
      IR.walk(ir) { calls = true if it.is_a?(IR::Call) }
      return c unless calls

      name = temp_name('value')
      @out.line("#{Types.c_value(ir.type)} #{name} = #{c.flat};")
      text(name)
    end

    def negate_int(ir)
      inner = value(ir.operand)
      if ir.overflow
        inner = reusable(ir.operand, inner)
        assert_line("#{operand(inner, EQUALITY + 1)} != #{bound(ir.type, :min)}")
      end
      # The operand is negated in `int64_t` (C would negate an unsigned one
      # in its type).
      inner = text("(int64_t)#{operand(inner, UNARY)}", UNARY) unless c_int(ir.operand) == Types::I64
      inner_text = inner.flat.start_with?('-') ? "(#{inner.flat})" : operand(inner, UNARY)
      text("-#{inner_text}", UNARY)
    end

    # Blocks.

    # `array.bsearch_index { ... } || fallback`: the function of the array
    # gives the length of the array if no element is found, which is the
    # fallback or is replaced by it.
    def bsearch_index(ir)
      array = value(ir.array)
      call = Call.new(array_fn(ir.array.type, :bsearch_index), [array, text(@block_names[ir.block]), text(block_context(ir.block))])
      return call if ir.fallback.is_a?(IR::ArraySize) && same_place?(ir.fallback.array, ir.array)

      name = temp_name('index')
      @out.statement("size_t #{name} = ", call, ';')
      lines = @out.capture { @fallback = value(ir.fallback) }
      @out.line("if (#{name} == #{operand(array, PRIMARY)}->len) {")
      @out.add_indented(lines)
      @out.indented { @out.line("#{name} = #{@fallback.flat};") }
      @out.line('}')
      text(name)
    end

    # Whether two expressions are the same variable.
    def same_place?(a, b)
      case [a, b]
      in [IR::LocalRef, IR::LocalRef] then a.local.equal?(b.local)
      in [IR::FieldRef, IR::FieldRef] then a.field.name == b.field.name
      else false
      end
    end

    # Two integers of C are compared as their values, with casts where the
    # usual conversions of C would turn a signed value unsigned.
    def compare(ir)
      prec = %i[== !=].include?(ir.op) ? EQUALITY : RELATIONAL
      left = value(ir.left)
      right = value(ir.right)
      if ir.left.type.is_a?(Types::Array) || ir.left.type.is_a?(Types::Bits)
        fn = ir.left.type.is_a?(Types::Bits) ? bits_fn(ir.left.type, :equal) : array_fn(ir.left.type, :equal)
        equal = Call.new(fn, [left, right])
        return ir.op == :== ? equal : text("!#{equal.flat}", UNARY)
      end
      left, right = compare_casts(ir.left, ir.right, left, right) if ir.left.type.is_a?(Types::Int)
      text("#{operand(left, prec)} #{ir.op} #{operand(right, prec + 1)}", prec)
    end

    def compare_casts(left_ir, right_ir, left, right)
      lt = c_int(left_ir)
      rt = c_int(right_ir)
      return [left, right] if lt.signed? == rt.signed? || left_ir.is_a?(IR::IntLit) || right_ir.is_a?(IR::IntLit)

      signed, unsigned = lt.signed? ? [lt, rt] : [rt, lt]
      return [left, right] if signed.max > unsigned.max

      if lt.signed?
        [text("(#{rt.c})#{operand(left, UNARY)}", UNARY), right]
      else
        [left, text("(#{lt.c})#{operand(right, UNARY)}", UNARY)]
      end
    end

    # The C type of an integer expression as C sees it.
    def c_int(ir) = ir.is_a?(IR::Convert) && !ir.cast ? c_int(ir.value) : ir.type

    def logic(ir)
      op, prec = ir.op == :and ? ['&&', AND] : ['||', OR]
      left = value(ir.left)
      right_lines = @out.capture { @right = value(ir.right) }
      right = @right
      if right_lines.empty?
        # clang wants && in || in parentheses.
        right_text = ir.op == :or && right.prec == AND ? "(#{right.flat})" : operand(right, prec + 1)
        # The operands of the same operator on the left are those of one chain.
        return Chain.new(op, [*left.operands, right_text], prec) if left.is_a?(Chain) && left.op == op

        left_text = ir.op == :or && left.prec == AND ? "(#{left.flat})" : operand(left, prec)
        return Chain.new(op, [left_text, right_text], prec)
      end

      temp = temp_name(ir.op == :and ? 'both' : 'either')
      @out.line("bool #{temp} = #{left.flat};")
      @out.line("if (#{ir.op == :and ? temp : "!#{temp}"}) {")
      @out.add_indented(right_lines)
      @out.indented { @out.line("#{temp} = #{right.flat};") }
      @out.line('}')
      text(temp)
    end

    # The negation of a condition: a comparison turned over.
    def negate(ir)
      case ir
      when IR::Not then value(ir.operand)
      when IR::Compare
        opposite = { :< => :>=, :<= => :>, :> => :<=, :>= => :<, :== => :!=, :!= => :== }.fetch(ir.op)
        value(ir.with(op: opposite))
      when IR::ArrayEmpty then text("#{operand(value(ir.array), PRIMARY)}->len != 0", EQUALITY)
      when IR::Present then present(ir.value, false)
      when IR::IsA then tag_test(ir, '!=')
      else text("!#{operand(value(ir), UNARY)}", UNARY)
      end
    end

    # `cond ? a : b`, or, if a value needs statements before it, an `if` that
    # assigns a temporary variable (the condition is not made twice).
    def choice(ir)
      lines = attempt do
        @cond = value(ir.cond)
        @then = value(ir.then_value)
        @else = value(ir.else_value)
      end
      flat = "#{operand(@cond, CONDITIONAL + 1)} ? #{operand(@then, CONDITIONAL + 1)} : #{operand(@else, CONDITIONAL)}"
      # One too long for a line (with an assignment before it) is an if.
      return text(flat, CONDITIONAL) unless lines || @out.indent_text.size + flat.size + CHOICE_ROOM > COLUMNS

      hoist(ir)
    end

    # The lines that the block writes, kept if there are none (and `nil`
    # returned), or taken out with the temporary variables that they declare
    # forgotten, for the caller to write them otherwise.
    def attempt(&)
      temps = @temps.dup
      lines = @out.capture(&)
      return nil if lines.empty?

      @temps = temps
      lines
    end

    # `[a, b].max` (and `min`) and `x.bit_length`: the functions of the header.
    def int_function(ir)
      return Call.new(bit_length_fn(ir.type), [value(ir.operand)]) if ir.is_a?(IR::BitLength)

      Call.new(min_max_fn(ir.op, ir.type), [value(ir.left), value(ir.right)])
    end

    def int_test(ir)
      x = value(ir.operand)
      case ir.test
      when :odd then text("#{operand(x, MULTIPLICATIVE)} % 2 != 0", EQUALITY)
      when :even then text("#{operand(x, MULTIPLICATIVE)} % 2 == 0", EQUALITY)
      when :zero then text("#{operand(x, EQUALITY)} == 0", EQUALITY)
      when :positive then text("#{operand(x, RELATIONAL)} > 0", RELATIONAL)
      end
    end

    def compose(ir)
      Braced.new(ir.type.c, ir.type.fields.zip(ir.values).map { |field, v| [field, value(v)] })
    end

    # Makes the value of `ir` into a new temporary variable, and returns it.
    def hoist(ir)
      name = temp_name(temp_base(ir))
      type = ir.type
      case ir
      when IR::Quantified then quantified_into(name, ir, declare: true)
      when IR::CaseValue, IR::Choice
        @out.line("#{Types.c_value(type)} #{name};")
        branch_into(name, ir, true)
      when IR::SortedCopy
        @out.line("#{Types.c_value(type)} #{name};")
        sorted_copy_into(name, ir)
      when IR::MapCache
        @out.line("#{Types.c_value(type)} #{name};")
        cache_into(name, ir)
      when IR::NewInstance then new_instance_into(name, ir)
      when IR::ArrayLiteral
        @out.line("#{Types.c_value(type)} #{name};")
        array_literal_into(name, ir)
      else
        @out.line("#{Types.c_value(type)} #{name};")
        call_checked(fallible_call(ir, text("&#{name}")))
      end
      text(name)
    end

    def temp_base(ir)
      case ir
      when IR::Call then Kikyo.snake(ir.callee.name.to_s.delete_suffix('?').delete_suffix('!'))
      when IR::NewArray, IR::ArrayLiteral then 'array'
      when IR::NewInstance then Kikyo.snake(ir.type.klass.names.last)
      when IR::Slice then 'part'
      when IR::NewMap then ir.type.is_a?(Types::Set) ? 'set' : 'map'
      when IR::MapCache then 'cached'
      when IR::DupArray then 'copy'
      when IR::SortedCopy then 'sorted'
      when IR::Uniq then 'unique'
      when IR::Flatten then 'flat'
      when IR::Concat then 'joined'
      when IR::Quantified then { any: 'found', all: 'all', none: 'none' }.fetch(ir.kind)
      else 'value'
      end
    end

    # A new instance of a translated class into `lvalue` (declared): its
    # struct in the arena, zero, and then initialized.
    def new_instance_into(lvalue, ir)
      type = ir.type
      allocated = temp_name('allocated')
      @out.line("void* #{allocated} = NULL;")
      call_checked(Call.new('ink_compiler_alloc', [text('compiler'), text("sizeof(#{type.c})"), text("&#{allocated}")]))
      @out.line("#{Types.c_value(type)} #{lvalue} = (#{Types.c_value(type)})#{allocated};")
      @out.line("*#{lvalue} = (#{type.c}){0};")
      return unless ir.init

      args = [*(ir.init.fallible ? [text('compiler')] : []), text(lvalue), *ir.args.map { value(it) }]
      call = Call.new(ir.init.c_name, args)
      ir.init.fallible ? call_checked(call) : @out.statement('', call, ';')
    end

    # A sorted copy of an array into `lvalue`: the copy, sorted in place.
    def sorted_copy_into(lvalue, ir)
      type = ir.type
      call_checked(Call.new(array_fn(type, :dup), [text('compiler'), value(ir.array), text(address_of(lvalue))]))
      context = block_context(ir.block)
      call_checked(Call.new(array_fn(type, :sort), [text('compiler'), text(lvalue), text(@block_names[ir.block]), text(context)]))
    end

    def quantified_into(lvalue, ir, declare: false)
      found, initial = { any: %w[true false], all: %w[false true], none: %w[false true] }.fetch(ir.kind)
      @out.line("#{'bool ' if declare}#{lvalue} = #{initial};")
      array = loop_array(ir.array)
      index = fresh_index
      @loop_indices.push(index)
      @out.line("for (size_t #{index} = 0; #{index} < #{array}->len; #{index}++) {")
      @out.indented do
        element_lines(ir.array.type.elem, ir.params, "#{array}->items[#{index}]")
        cond = ir.kind == :all ? negate(ir.cond) : value(ir.cond)
        @out.line("if (#{cond.flat}) {")
        @out.indented do
          @out.line("#{lvalue} = #{found};")
          @out.line('break;')
        end
        @out.line('}')
      end
      @out.line('}')
      @loop_indices.pop
    end
  end
end
