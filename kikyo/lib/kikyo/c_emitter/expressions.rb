# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The C of the expressions. An operation or a conversion of integers that
    # `Checker` cannot prove in its type is asserted to be in it; the assertion
    # reads the operands again, which have no effects.
    module Expressions
      include CCode

      # The columns that a conditional expression leaves for the assignment before it.
      CHOICE_ROOM = 20

      BITS_FUNCTIONS = { :| => :or, :& => :and, :^ => :xor, :>> => :shift_right }.freeze

      BITWISE = { :| => CCode::BIT_OR, :& => CCode::BIT_AND, :^ => CCode::BIT_XOR, :>> => CCode::SHIFT, :<< => CCode::SHIFT }.freeze

      private

      def convert(ir)
        inner = value(ir.value)
        if Kikyo::Checks.for(ir)
          inner = reusable(ir.value, inner)
          assert_in(range_of(ir.value), inner, ir.type)
        end
        ir.cast ? text("(#{c_type(ir.type)})#{operand(inner, UNARY)}", UNARY) : inner
      end

      def bits_value(ir)
        return int_bits_value(ir) if bits_type(ir)&.int

        case ir
        when IR::Bitwise then bitwise(ir)
        when IR::BitsLit then text(CCode.bits_literal(ir.type, ir.value))
        when IR::BitsBit then Call.new(bits_fn(ir.type, :bit), [value(ir.index)])
        when IR::BitsOp then Call.new(bits_fn(ir.type, BITS_FUNCTIONS.fetch(ir.op)), [value(ir.left), value(ir.right)])
        when IR::BitsTest
          return single_bit_test(ir) if ir.right.is_a?(IR::BitsBit)

          Call.new(bits_fn(ir.left.type, :"#{ir.test}_bits"), [value(ir.left), *(ir.right ? [value(ir.right)] : [])])
        when IR::BitsSize then Call.new(bits_fn(ir.bits.type, ir.which), [value(ir.bits)])
        end
      end

      def single_bit_test(ir)
        has = Call.new(bits_fn(ir.left.type, :has_bit), [value(ir.left), value(ir.right.index)])
        ir.test == :none ? text("!#{has.flat}", UNARY) : has
      end

      # The operands that are operations are in parentheses, as clang wants them.
      def bitwise(ir)
        left = before_index_write(ir.left, ir.right)
        right = value(ir.right)
        if %i[^ |].include?(ir.op) && [ir.left, ir.right].any? { range_of(it).begin.negative? }
          return text("(int64_t)#{operand(left, UNARY)} #{ir.op} (int64_t)#{operand(right, UNARY)}", BITWISE.fetch(ir.op))
        end

        if ir.op == :>> && range_of(ir.left).begin.negative?
          x = operand(reusable(ir.left, left), UNARY)
          n = operand(right, UNARY)
          return text("(#{x} < 0 ? -1 - ((-1 - (int64_t)#{x}) >> #{n}) : (int64_t)#{x} >> #{n})")
        end
        return text("(int64_t)#{operand(left, UNARY)} * (INT64_C(1) << #{operand(right, UNARY)})", BITWISE.fetch(:<<)) if ir.op == :<< && ir.type.signed?
        if ir.op == :& && [ir.left, ir.right].any? { range_of(it).begin.negative? }
          return text("(#{c_type(ir.type)})((uint64_t)#{operand(left, UNARY)} & (uint64_t)#{operand(right, UNARY)})", UNARY)
        end

        if (check = Kikyo::Checks.for(ir))
          right = reusable(ir.right, right)
          assert_line("#{operand(right, RELATIONAL + 1)} < #{check.width}")
          left = reusable(ir.left, left) if check.result
          assert_line("#{operand(left, RELATIONAL + 1)} <= #{Types::BOUNDS.fetch(c_type(ir.type))[1]} >> #{operand(right, UNARY)}") if check.result
        end
        text("#{operand(left, UNARY)} #{ir.op} #{operand(right, UNARY)}", BITWISE.fetch(ir.op))
      end

      def value(ir)
        case ir
        when IR::IntLit then text(int_text(ir))
        when IR::BoolLit then text(ir.value.to_s)
        when IR::EnumLit then text(ir.type.constant(ir.symbol))
        when IR::ConstRef then text(ir.const.c)
        when IR::SelfRef then text('self')
        when IR::LocalRef then local_value(ir.local)
        when IR::FieldRef then field_value('self->', @method.namespace, ir.field.name)
        when IR::AssignedIndex
          index = save_value('index', ir.type, value(ir.value))
          @out.line("#{lvalue(ir.target)} = #{index};")
          text(index)
        when IR::Builtin then builtin_value(ir)
        when IR::Member then member(ir)
        when IR::InstanceField then field_value(deref(value(ir.instance)), ir.instance.type.klass, ir.field.name)
        when IR::Arith then arith(ir)
        when IR::Modulo
          x = save_value('dividend', Types::I64, value(ir.left))
          d = save_value('divisor', Types::INTS.fetch(:u64), value(ir.right))
          # -(x + 1) is representable even for INT64_MIN.
          text("(#{c_type(ir.type)})(#{x} < 0 ? #{d} - 1 - (uint64_t)(-(#{x} + 1)) % #{d} : (uint64_t)#{x} % #{d})", UNARY)
        when IR::FloorDiv then floor_div(ir)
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
        when IR::Compose, IR::FixedArrayLiteral, IR::FixedElement then struct_value(ir)
        when IR::ToUnion then to_union(ir)
        when IR::Call
          return text(ir.callee.literal.to_s) if ir.foldable?
          return hoist(ir) if ir.callee.fallible

          args = thrown_to(ir.callee)
          args << (ir.receiver ? value(ir.receiver) : text('self')) if ir.callee.instance? && ir.callee.uses_self
          args.concat(call_args(ir.callee, ir.args))
          Call.new(ir.callee.c_name, args)
        when *Calls::DIRECT_ALLOCATIONS, *NEW_ARRAYS, IR::CaseValue, IR::Quantified, IR::SortedCopy, IR::ArrayLiteral,
             IR::ArrayCache, IR::MapCache, IR::NewInstance
          hoist(ir)
        when IR::Bitwise, IR::BitsLit, IR::BitsBit, IR::BitsOp, IR::BitsTest, IR::BitsSize then bits_value(ir)
        when IR::With then with(ir)
        when IR::NilLit then text(c_nil(ir.type))
        when IR::Some then some(ir)
        when IR::Present then present(ir.value, true)
        when IR::Unwrap then unwrap(ir)
        when IR::Narrowed, IR::ExceptionCode then value(ir.value)
        when IR::Variant then text("#{operand(value(ir.value), PRIMARY)}.as.#{ir.value.type.member_of(ir.record)}")
        when IR::IsA then tag_test(ir, '==')
        when IR::Tag then text("#{operand(value(ir.value), PRIMARY)}.tag")
        when IR::CCall then c_call_value(ir)
        when IR::CStruct then text("*#{operand(value(ir.object), UNARY)}", UNARY)
        else raise "unknown expression #{ir.class}"
        end
      end

      def with(ir)
        pointer = c_struct_pointer(ir.base)
        base =
          if pointer
            "#{operand(stable(pointer, Types::Opaque.new(name: nil, c: "const #{c_type(ir.type)}*", stem: nil), 'base'), PRIMARY)}->"
          else
            dot(stable(value(ir.base), ir.base.type, 'base'))
          end
        values = ir.values.to_h
        fields = ir.type.fields.map do |field|
          [field, values.key?(field) ? value(values[field]) : text("#{base}#{field}")]
        end
        Braced.new(c_type(ir.type), fields)
      end

      def int_text(ir)
        slice = ir.node.is_a?(Prism::IntegerNode) ? ir.node.slice.delete('_') : ir.value.to_s
        slice = ir.value.to_s unless slice.match?(/\A(?:0x[0-9a-fA-F]+|\d+)\z/i) && Integer(slice) == ir.value
        slice
      end

      def logic(ir)
        op, prec = ir.op == :and ? ['&&', AND] : ['||', OR]
        left = value(ir.left)
        right_lines = @out.indented { @out.capture { @right = value(ir.right) } }
        right = @right
        if right_lines.empty?
          # clang wants && in || in parentheses.
          right_text = ir.op == :or && right.prec == AND ? "(#{right.flat})" : operand(right, prec + 1)
          return Chain.new(op, [*left.operands, right_text], prec) if left.is_a?(Chain) && left.op == op

          left_text = ir.op == :or && left.prec == AND ? "(#{left.flat})" : operand(left, prec)
          return Chain.new(op, [left_text, right_text], prec)
        end

        temp = temp_name(ir.op == :and ? 'both' : 'either')
        @out.line("bool #{temp} = #{left.flat};")
        @out.line("if (#{ir.op == :and ? temp : "!#{temp}"}) {")
        @out.add(right_lines)
        @out.indented { @out.line("#{temp} = #{right.flat};") }
        @out.line('}')
        text(temp)
      end

      def negate(ir)
        case ir
        when IR::Not then value(ir.operand)
        when IR::Compare
          return text("!#{operand(value(ir), UNARY)}", UNARY) if ir.op == :equal?

          opposite = { :< => :>=, :<= => :>, :> => :<=, :>= => :<, :== => :!=, :!= => :== }.fetch(ir.op)
          value(ir.with(op: opposite))
        when IR::ArrayEmpty then empty_test(ir.array, '!=')
        when IR::Present then present(ir.value, false)
        when IR::IsA then tag_test(ir, '!=')
        else text("!#{operand(value(ir), UNARY)}", UNARY)
        end
      end

      def choice(ir)
        lines = attempt do
          @cond = value(ir.cond)
          @then = value(ir.then_value)
          @else = value(ir.else_value)
        end
        flat = "#{operand(@cond, CONDITIONAL + 1)} ? #{operand(@then, CONDITIONAL + 1)} : #{operand(@else, CONDITIONAL)}"
        return text(flat, CONDITIONAL) unless lines || @out.indent_text.size + flat.size + CHOICE_ROOM > COLUMNS

        hoist(ir)
      end

      # nil if the block writes no lines; otherwise its lines, taken out with
      # their temporary variables forgotten, for the caller to write otherwise.
      def attempt(&)
        temps = @temps.dup
        lines = @out.capture(&)
        return nil if lines.empty?

        @temps = temps
        lines
      end

      def int_function(ir)
        return Call.new(bit_length_fn(ir.type), [value(ir.operand)]) if ir.is_a?(IR::BitLength)

        Call.new(min_max_fn(ir.op, ir.type), [value(ir.left), value(ir.right)])
      end

      def struct_value(ir)
        case ir
        when IR::Compose then Braced.new(c_type(ir.type), ir.type.fields.zip(ir.values).map { |field, v| [field, value(v)] })
        when IR::FixedArrayLiteral then Initializer.new(ir.elements.map { value(it) })
        else text("#{member(IR::Member.new(ir.base, ir.field, ir.node)).flat}[#{value(ir.index).flat}]")
        end
      end
    end
  end
end
