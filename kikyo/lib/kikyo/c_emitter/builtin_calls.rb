# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module BuiltinCalls
      include CCode

      private

      def builtin_value(ir)
        case ir
        when IR::ArraySize then length_of(ir.array)
        when IR::ByteSize then length_of(ir.string)
        when IR::ArrayEmpty then empty_test(ir.array, '==')
        when IR::Element then element(ir)
        when IR::IntTest then int_test(ir)
        when IR::Contains then Call.new(array_fn(ir.array.type, :include), [value(ir.array), value(ir.value)])
        when IR::MapHas then Call.new(array_fn(ir.map.type, :include), [value(ir.map), value(ir.key)])
        when IR::GetByte then text("#{deref(value(ir.string))}items[#{value(ir.index).flat}]")
        when IR::PushValue then push_value(ir)
        when IR::ArrayMax then Call.new(array_fn(ir.array.type, :max), [nonempty(ir.array)])
        when IR::Pop then pop(ir)
        else raise "unknown builtin #{ir.class}"
        end
      end

      def length_of(receiver) = text("#{deref(value(receiver))}len")

      def empty_test(receiver, op) = text("#{length_of(receiver).flat} #{op} 0", EQUALITY)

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
        array = deref(value(ir.array))
        text("#{array}items[#{element_index(ir, array).flat}]")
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

      def push_item(ir)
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

      def nonempty(array_ir)
        array = stable(value(array_ir), array_ir.type, 'array')
        assert_line("#{deref(array)}len > 0")
        array
      end

      def pop(ir)
        array = deref(nonempty(ir.array))
        name = temp_name('last')
        @out.line("#{c_value(ir.type)} #{name} = #{array}items[#{array}len - 1];")
        @out.line("#{array}len--;")
        text(name)
      end
    end
  end
end
