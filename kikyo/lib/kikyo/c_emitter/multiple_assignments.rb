# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The multiple assignments, which read all the values before they write any
    # of the targets.
    module MultipleAssignments
      include CCode

      private

      def slice_store(ir)
        array = save_value('array', ir.array.type, value(ir.array))
        start = save_value('start', Types::USIZE, value(ir.index))
        length = save_value('length', Types::USIZE, value(ir.length))
        source = save_value('source', ir.source.type, value(ir.source))
        @out.line("if (#{start} > #{array}->len || #{length} > #{array}->len - #{start} || #{source}->len != #{length}) abort();")
        if ir.array.type.elem == ir.source.type.elem
          @out.line("if (#{length}) memmove(#{array}->items + #{start}, #{source}->items, #{length} * sizeof(*#{source}->items));")
        else
          i = fresh_index
          @out.line("for (size_t #{i} = 0; #{i} < #{length}; #{i}++) #{array}->items[#{start} + #{i}] = #{source}->items[#{i}];")
        end
      end

      def tuple_store(ir)
        array = save_value('array', ir.array.type, value(ir.array))
        start = save_value('start', Types::USIZE, value(ir.index))
        tuple = save_value('tuple', ir.tuple.type, value(ir.tuple))
        fields = ir.tuple.type.fields
        assert_line("#{start} <= #{array}->len && #{fields.size} <= #{array}->len - #{start}")
        fields.each_with_index { |field, i| @out.line("#{array}->items[#{start} + #{i}] = #{tuple}.#{field};") }
      end

      def multi_assign(ir)
        targets = ir.targets.map { multi_assign_place(it) }
        temps = ir.targets.zip(ir.values).map { |target, rhs| save_value('value', target.type, value(rhs)) }
        targets.zip(temps).each { |t, v| @out.line("#{t} = #{v};") }
      end

      def multi_assign_place(target)
        case target
        when IR::ElementTarget, IR::Element
          array = save_value('array', target.array.type, value(target.array))
          index = save_value('index', Types::USIZE, element_index(target, "#{array}->"))
          "#{array}->items[#{index}]"
        when IR::MemberTarget, IR::Member then "#{multi_assign_place(target.base)}.#{target.field}"
        when IR::FieldTarget then "self->#{target.field.name}"
        when IR::FieldRef then value(target).flat
        when IR::LocalTarget then target.local.c_name
        end
      end
    end
  end
end
