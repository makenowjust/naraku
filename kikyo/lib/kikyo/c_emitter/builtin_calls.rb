# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module BuiltinCalls
      include CCode

      private

      def array_mutation(ir, discard: false)
        array = stable(value(ir.array), ir.array.type, 'array')
        if ir.operation == :clear
          @out.line("#{deref(array)}len = 0;")
        else
          args = ir.args.map.with_index do |arg, i|
            i.zero? && ir.operation == :set && !arg.is_a?(IR::IntLit) ? hoist(arg) : value(arg)
          end
          fn = array_fn(ir.array.type, ir.operation)
          call = Call.new(fn, [text(ctx), arena_for(ir), array, *args])
          return text(save_value('assigned', ir.type, call)) if ir.operation == :set && !discard

          call_statement(call)
        end
        array
      end

      def builtin_value(ir)
        case ir
        when IR::MapFetch then Call.new(array_fn(ir.array.type, :fetch), [value(ir.array), value(ir.index), value(ir.fallback)])
        when IR::Lookup then Call.new(array_fn(ir.array.type, :get), [value(ir.array), value(ir.index)])
        when IR::ArrayMutation then array_mutation(ir)
        when IR::ArraySize then length_of(ir.array)
        when IR::ByteSize then length_of(ir.string)
        when IR::ArrayEmpty then empty_test(ir.array, '==')
        when IR::Element then element(ir)
        when IR::IntBit then int_bit(ir)
        # -1 - x fits i64 even for INT64_MIN.
        when IR::Complement then text("-1 - (int64_t)#{operand(value(ir.operand), UNARY)}", ADDITIVE)
        when IR::IntTest then int_test(ir)
        when IR::Contains then Call.new(array_fn(ir.array.type, :include), [value(ir.array), value(ir.value)])
        when IR::MapHas then Call.new(array_fn(ir.map.type, :include), [value(ir.map), value(ir.key)])
        when IR::GetByte then text("#{deref(value(ir.string))}items[#{value(ir.index).flat}]")
        when IR::Rotate then text(save_value('rotated', ir.type, rotate_call(ir)))
        when IR::PushValue then push_value(ir)
        when IR::ArrayMax then Call.new(array_fn(ir.array.type, :max), [nonempty(ir)])
        when IR::Pop then pop(ir)
        else raise "unknown builtin #{ir.class}"
        end
      end

      def rotate_call(ir) = Call.new(array_fn(ir.array.type, :rotate), [value(ir.array), value(ir.count)])

      def length_of(receiver) = text("#{deref(value(receiver))}len")

      def empty_test(receiver, op) = text("#{length_of(receiver).flat} #{op} 0", EQUALITY)

      def int_bit(ir)
        # Convert before shifting so negative receivers have well-defined low bits.
        # Beyond bit 63 Ruby repeats the sign bit, including for narrow signed types.
        type = ir.operand.type
        return bit_in_set(ir) if type.is_a?(Types::Bits) && !type.int

        x = value(ir.operand)
        index = value(ir.index)
        return text("(uint32_t)(((uint64_t)#{operand(x, UNARY)} >> #{index.flat}) & 1u)", UNARY) if ir.index.is_a?(IR::IntLit) && ir.index.value.between?(0, 63)

        word = temp_name('word')
        bit = temp_name('bit')
        @out.line("uint64_t #{word} = (uint64_t)#{operand(x, UNARY)};")
        @out.line("int64_t #{bit} = #{index.flat};")
        high = type.is_a?(Types::Int) && type.signed? ? "#{word} >> 63" : '0'
        text("(uint32_t)(#{bit} < 0 ? 0 : #{bit} >= 64 ? #{high} : (#{word} >> #{bit}) & 1u)", UNARY)
      end

      def bit_in_set(ir)
        type = ir.operand.type
        set = temp_name('set')
        bit = temp_name('bit')
        @out.line("#{type.c} #{set} = #{value(ir.operand).flat};")
        @out.line("int64_t #{bit} = #{value(ir.index).flat};")
        text("(uint32_t)(#{bit} >= 0 && #{bit} < #{type.width} && #{bits_fn(type, :has_bit)}(#{set}, (size_t)#{bit}))", UNARY)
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

      def element(ir)
        return text("#{ir.array.const.c}(#{value(ir.index).flat})") if ir.array.is_a?(IR::ConstRef) && ir.array.type.is_a?(Types::FrozenArray)

        return Call.new(array_fn(ir.array.type, :get), [value(ir.array), value(ir.index)]) if Kikyo::Checks.optional_read?(ir)

        check = Kikyo::Checks.for(ir)
        if check.is_a?(Kikyo::Checks::Index) && check.failure == :throw
          array = loop_array(ir.array)
          index = save_value('index', Types::USIZE, value(ir.index))
          @out.line("if (#{index} >= #{array}len) {")
          @out.indented { throw_statement(text(runtime.errors.internal)) }
          @out.line('}')
          return text("#{array}items[#{index}]")
        end

        array = deref(value(ir.array))
        index = element_index(ir, array).flat
        checked = check.is_a?(Kikyo::Checks::Index) && check.failure == :abort
        index = checked_index(array, index) if checked
        item = text("#{array}items[#{index}]")
        if checked && ir.type.is_a?(Types::Optional)
          name = save_value('item', ir.type, item)
          @out.line("if (#{name} == #{c_nil(ir.type)}) abort();")
          return text(name)
        end
        item
      end

      # Dispatch indices are pure expressions over the address parameter.
      def checked_index(array, index)
        "(uint64_t)(#{index}) < #{array}len ? (#{index}) : (abort(), 0)"
      end

      # `array` is the start of the members of the array.
      def element_index(ir, array)
        return value(ir.index) if ir.index

        ir.which == :first ? text('0') : text("#{array}len - 1", ADDITIVE)
      end

      def push_value(ir)
        array = stable(value(ir.array), ir.array.type, 'array')
        call_statement(Call.new(array_fn(ir.array.type, :push), [text(ctx), arena_for(ir), array, value(ir.value)]))
        array
      end

      def push_chain(ir, target, items)
        array = stable(value(target), target.type, 'array')
        call_statement(Call.new(array_fn(target.type, :room_for), [text(ctx), arena_for(ir), array, text(items.size.to_s)]))
        place = deref(array)
        items.each do |item|
          @out.statement("#{place}items[#{place}len] = ", value(item), ';')
          @out.line("#{place}len++;")
        end
      end

      def push_item(ir)
        chain = IR.push_chain(ir)
        return push_chain(ir, *chain) if chain

        unless IR.push_in_place?(ir)
          array = value(ir.array)
          item = value(ir.value)
          return call_statement(Call.new(array_fn(ir.array.type, :push), [text(ctx), arena_for(ir), array, item]))
        end

        array = stable(value(ir.array), ir.array.type, 'array')
        item = value(ir.value)
        call_statement(Call.new(array_fn(ir.array.type, :room), [text(ctx), arena_for(ir), array]))
        @out.statement("#{deref(array)}items[#{deref(array)}len] = ", item, ';')
        @out.line("#{deref(array)}len++;")
      end

      def nonempty(ir)
        array_ir = Kikyo::Checks.for(ir).array
        array = stable(value(array_ir), array_ir.type, 'array')
        assert_line("#{deref(array)}len > 0")
        array
      end

      def pop(ir)
        array = deref(nonempty(ir))
        name = temp_name('last')
        @out.line("#{c_value(ir.type)} #{name} = #{array}items[#{array}len - 1];")
        @out.line("#{array}len--;")
        text(name)
      end
    end
  end
end
