# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The multiple assignments, which read all the values before they write any
    # of the targets.
    module MultipleAssignments
      include CCode

      private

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
        when IR::FieldRef then value(target).flat
        when IR::LocalTarget then target.local.c_name
        end
      end
    end
  end
end
