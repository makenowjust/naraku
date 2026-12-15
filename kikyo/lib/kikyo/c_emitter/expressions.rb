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

      PLACE = /\A[a-z_][a-z0-9_]*(?:(?:->|\.)[a-z_][a-z0-9_]*)*\z/

      private

      def convert(ir)
        inner = value(ir.value)
        if ir.check
          inner = reusable(ir.value, inner)
          assert_in(range_of(ir.value), inner, ir.type)
        end
        ir.cast ? text("(#{ir.type.c})#{operand(inner, UNARY)}", UNARY) : inner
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
        left = value(ir.left)
        right = value(ir.right)
        if ir.check
          right = reusable(ir.right, right)
          assert_line("#{operand(right, RELATIONAL + 1)} < #{ir.type.max.bit_length}")
          left = reusable(ir.left, left) if ir.op == :<<
          assert_line("#{operand(left, RELATIONAL + 1)} <= #{Types::BOUNDS.fetch(ir.type.c)[1]} >> #{operand(right, UNARY)}") if ir.op == :<<
        end
        text("#{operand(left, UNARY)} #{ir.op} #{operand(right, UNARY)}", BITWISE.fetch(ir.op))
      end

      def value(ir)
        case ir
        when IR::IntLit then text(int_text(ir))
        when IR::BoolLit then text(ir.value.to_s)
        when IR::EnumLit then text(ir.type.constant(ir.symbol))
        when IR::ConstRef then text(ir.const.c)
        when IR::LocalRef then local_value(ir.local)
        when IR::FieldRef then field_value('self->', @method.namespace, ir.field.name)
        when IR::Element then element(ir)
        when IR::ArraySize then text("#{deref(value(ir.array))}len")
        when IR::ArrayEmpty then text("#{deref(value(ir.array))}len == 0", EQUALITY)
        when IR::Member then member(ir)
        when IR::InstanceField then field_value(deref(value(ir.instance)), ir.instance.type.klass, ir.field.name)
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
        when IR::Compose, IR::FixedArrayLiteral, IR::FixedElement then struct_value(ir)
        when IR::ToUnion then to_union(ir)
        when IR::Call
          return hoist(ir) if ir.callee.fallible

          args = thrown_to(ir.callee)
          args << (ir.receiver ? value(ir.receiver) : text('self')) if ir.callee.instance? && ir.callee.uses_self
          args.concat(call_args(ir.callee, ir.args))
          Call.new(ir.callee.c_name, args)
        when IR::NewArray, IR::FilledArray, IR::DupArray, IR::CaseValue, IR::Quantified, IR::Concat, IR::SortedCopy,
             IR::ArrayLiteral, IR::NewMap, IR::MapCache, IR::Uniq, IR::Flatten, IR::Slice, IR::NewInstance, IR::CArrayField,
             IR::MapArray, IR::BlockArray, IR::Freeze
          hoist(ir)
        when IR::Bitwise, IR::BitsLit, IR::BitsBit, IR::BitsOp, IR::BitsTest, IR::BitsSize then bits_value(ir)
        when IR::MapHas then Call.new(array_fn(ir.map.type, :include), [value(ir.map), value(ir.key)])
        when IR::With then with(ir)
        when IR::ByteSize then text("#{deref(value(ir.string))}len")
        when IR::GetByte then text("#{deref(value(ir.string))}items[#{value(ir.index).flat}]")
        when IR::PushValue then push_value(ir)
        when IR::ArrayMax then Call.new(array_fn(ir.array.type, :max), [nonempty(ir.array)])
        when IR::Pop then pop(ir)
        when IR::NilLit then text(Types.c_nil(ir.type))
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
            "#{operand(stable(pointer, Types::Opaque.new(name: nil, c: "const #{ir.type.c}*", stem: nil), 'base'), PRIMARY)}->"
          else
            dot(stable(value(ir.base), ir.base.type, 'base'))
          end
        values = ir.values.to_h
        fields = ir.type.fields.map do |field|
          [field, values.key?(field) ? value(values[field]) : text("#{base}#{field}")]
        end
        Braced.new(ir.type.c, fields)
      end

      def push_value(ir)
        array = stable(value(ir.array), ir.array.type, 'array')
        call_statement(Call.new(array_fn(ir.array.type, :push), [text('compiler'), arena_for(ir), array, value(ir.value)]))
        array
      end

      def push_item(ir)
        unless IR.push_in_place?(ir)
          array = value(ir.array)
          item = value(ir.value)
          return call_statement(Call.new(array_fn(ir.array.type, :push), [text('compiler'), arena_for(ir), array, item]))
        end

        array = stable(value(ir.array), ir.array.type, 'array')
        item = value(ir.value)
        call_statement(Call.new(array_fn(ir.array.type, :room), [text('compiler'), arena_for(ir), array]))
        @out.statement("#{deref(array)}items[#{deref(array)}len] = ", item, ';')
        @out.line("#{deref(array)}len++;")
      end

      def nonempty(array_ir)
        array = stable(value(array_ir), array_ir.type, 'array')
        assert_line("#{deref(array)}len > 0")
        array
      end

      def pop(ir)
        array = deref(nonempty(ir.array))
        name = temp_name('last')
        @out.line("#{Types.c_value(ir.type)} #{name} = #{array}items[#{array}len - 1];")
        @out.line("#{array}len--;")
        text(name)
      end

      def stable(expr, type, base)
        place =
          case expr
          when Address then expr.place
          when Deref then expr.pointer
          else expr.flat
          end
        return expr if place.match?(PLACE)

        text(save_value(base, type, expr))
      end

      def save_value(base, type, expr)
        name = temp_name(base)
        @out.statement("#{Types.c_value(type)} #{name} = ", expr, ';')
        name
      end

      def cache_into(lvalue, ir)
        map = stable(value(ir.map), ir.map.type, 'map')
        key = stable(value(ir.key), ir.key.type, 'key')
        index = temp_name('index')
        hash = temp_name('hash')
        @out.line("uint64_t #{hash};")
        @out.statement("size_t #{index} = ", Call.new(array_fn(ir.map.type, :find), [map, key, text("&#{hash}")]), ';')
        len = "#{deref(map)}len"
        if lvalue
          @out.line("if (#{index} < #{len}) {")
          @out.indented { @out.line("#{lvalue} = #{deref(map)}entries[#{index}].value;") }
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
          call_statement(Call.new(array_fn(ir.map.type, :put_with_hash), [text('compiler'), arena_for(ir), map, key, text(hash), result]))
        end
        @out.line('}')
      end

      def array_literal_into(lvalue, ir)
        @out.statement("#{lvalue} = ", Call.new(array_fn(ir.type, :new), [text('compiler'), arena_for(ir)]), ';')
        array_literal_items(text(lvalue), ir)
      end

      # The items of an array literal, in `array`, an empty array, at once.
      def array_literal_items(array, ir)
        return if ir.elements.empty?

        # Room for 2 at least, as `ink_compiler_grow` would make.
        cap = [ir.elements.size, 2].max
        call_statement(Call.new(array_fn(ir.type, :reserve), [text('compiler'), arena_for(ir), array, text(cap.to_s)]))
        ir.elements.each do |item|
          item_c = value(item)
          call_statement(Call.new(array_fn(ir.type, :push), [text('compiler'), arena_for(ir), array, item_c]))
        end
      end

      def int_text(ir)
        slice = ir.node.is_a?(Prism::IntegerNode) ? ir.node.slice.delete('_') : ir.value.to_s
        slice = ir.value.to_s unless slice.match?(/\A(?:0x[0-9a-fA-F]+|\d+)\z/i) && Integer(slice) == ir.value
        slice
      end

      def element(ir)
        array = deref(value(ir.array))
        text("#{array}items[#{element_index(ir, array).flat}]")
      end

      # `array` is the start of the members of the array.
      def element_index(ir, array)
        return value(ir.index) if ir.index

        ir.which == :first ? text('0') : text("#{array}len - 1", ADDITIVE)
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
          opposite = { :< => :>=, :<= => :>, :> => :<=, :>= => :<, :== => :!=, :!= => :== }.fetch(ir.op)
          value(ir.with(op: opposite))
        when IR::ArrayEmpty then text("#{deref(value(ir.array))}len != 0", EQUALITY)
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

      def int_test(ir)
        x = value(ir.operand)
        case ir.test
        when :odd then text("#{operand(x, MULTIPLICATIVE)} % 2 != 0", EQUALITY)
        when :even then text("#{operand(x, MULTIPLICATIVE)} % 2 == 0", EQUALITY)
        when :zero then text("#{operand(x, EQUALITY)} == 0", EQUALITY)
        when :positive then text("#{operand(x, RELATIONAL)} > 0", RELATIONAL)
        when :negative then text("#{operand(x, RELATIONAL)} < 0", RELATIONAL)
        end
      end

      def struct_value(ir)
        case ir
        when IR::Compose then Braced.new(ir.type.c, ir.type.fields.zip(ir.values).map { |field, v| [field, value(v)] })
        when IR::FixedArrayLiteral then Initializer.new(ir.elements.map { value(it) })
        else text("#{member(IR::Member.new(ir.base, ir.field, ir.node)).flat}[#{value(ir.index).flat}]")
        end
      end

      def hoist(ir)
        name = temp_name(temp_base(ir))
        type = ir.type
        case ir
        when IR::Quantified then quantified_into(name, ir, declare: true)
        when IR::CaseValue, IR::Choice
          @out.line("#{Types.c_value(type)} #{name} = #{Types.c_zero(type)};")
          branch_into(name, ir, true)
        when IR::SortedCopy
          @out.line("#{Types.c_value(type)} #{name} = #{Types.c_zero(type)};")
          sorted_copy_into(name, ir)
        when IR::CCall then c_call_into(ir, [[name, type]])
        when IR::MapCache
          @out.line("#{Types.c_value(type)} #{name} = #{Types.c_zero(type)};")
          cache_into(name, ir)
        when IR::NewInstance then new_instance_into(name, ir)
        when IR::MapArray, IR::BlockArray, IR::Freeze then new_array_into(name, ir)
        when IR::ArrayLiteral
          @out.line("#{Types.c_value(type)} #{name} = #{Types.c_zero(type)};")
          array_literal_into(name, ir)
        else
          @out.statement("#{Types.c_value(type)} #{name} = ", fallible_call(ir), ';')
        end
        text(name)
      end

      def temp_base(ir)
        case ir
        when IR::Call then Names.snake(ir.callee.name.to_s.delete_suffix('?').delete_suffix('!'))
        when IR::NewArray, IR::ArrayLiteral, IR::BlockArray then 'array'
        when IR::MapArray then 'mapped'
        when IR::Freeze then temp_base(ir.array)
        when IR::NewInstance then Names.snake(ir.type.klass.names.last)
        when IR::Slice then 'part'
        when IR::NewMap then ir.type.is_a?(Types::Set) ? 'set' : 'map'
        when IR::MapCache then 'cached'
        when IR::DupArray then 'copy'
        when IR::SortedCopy then 'sorted'
        when IR::Uniq then 'unique'
        when IR::Flatten then 'flat'
        when IR::Concat then 'joined'
        when IR::Quantified then { any: 'found', all: 'all', none: 'none' }.fetch(ir.kind)
        when IR::CCall then c_base(ir.function.name)
        when IR::CArrayField then ir.field.to_s
        else 'value'
        end
      end

      def new_instance_into(lvalue, ir)
        type = ir.type
        alloc = cast_call(Types.c_value(type), 'ink_compiler_alloc', [text('compiler'), arena_for(ir), text("sizeof(#{type.c})")])
        @out.statement("#{Types.c_value(type)} #{lvalue} = ", alloc, ';')
        @out.line("*#{lvalue} = (#{type.c}){0};")
        return unless ir.init

        args = [*(ir.init.fallible ? [text('compiler'), arena_for(ir)] : thrown_to(ir.init)), text(lvalue), *call_args(ir.init, ir.args)]
        call_statement(Call.new(ir.init.c_name, args))
      end

      def sorted_copy_into(lvalue, ir)
        type = ir.type
        @out.statement("#{lvalue} = ", Call.new(array_fn(type, :dup), [text('compiler'), arena_for(ir), value(ir.array)]), ';')
        call_statement(sort_call(ir.block, arena_for(ir), text(lvalue)))
      end
    end
  end
end
