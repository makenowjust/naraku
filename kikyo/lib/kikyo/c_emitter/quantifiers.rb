# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # Loops for `any?`, `all?` and `none?` on arrays and integer sequences.
    module Quantifiers
      include CCode

      private

      def quantified_items(array)
        unless array.is_a?(IR::Items)
          c = loop_array(array)
          return ["#{c}items", "#{c}len"]
        end

        name = temp_name('items')
        @out.statement("const #{c_type(array.type.elem)} #{name}[] = ", Initializer.new(array.elements.map { value(it) }), ';')
        [name, array.elements.size.to_s]
      end

      def quantified_into(lvalue, ir, declare: false)
        found, initial = { any: %w[true false], all: %w[false true], none: %w[false true] }.fetch(ir.kind)
        @out.line("#{'bool ' if declare}#{lvalue} = #{initial};")
        index = fresh_index
        if ir.array.type.is_a?(Types::Sequence)
          sequence = save_value('sequence', ir.array.type, value(ir.array))
          len = "#{sequence}.len"
          element = "#{sequence}.first + (int64_t)#{index} * #{sequence}.step"
        else
          items, len = quantified_items(ir.array)
          element = "#{items}[#{index}]"
        end
        @loop_indices.push(index)
        @out.line("for (size_t #{index} = 0; #{index} < #{len}; #{index}++) {")
        @out.indented do
          element_lines(ir.array.type.elem, ir.params, element)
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
end
