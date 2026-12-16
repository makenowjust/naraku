# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Assignments
      include CCode

      private

      def assign(ir)
        target = ir.target
        return pointer_assign(target.local, value(ir.value)) if target.is_a?(IR::LocalTarget) && @record_pointers[target.local]

        if target.is_a?(IR::FieldTarget) && @embedded.embedded?(@method.namespace, target.field.name)
          embedded_into("self->#{target.field.name}", ir.value)
        elsif target.is_a?(IR::LocalTarget) && !@declared[target.local]
          local = target.local
          @declared[local] = true
          into(local.c_name, ir.value, declare: local.type)
        elsif (arith = compound(target, ir.value))
          right = value(arith.right)
          if ir.value.is_a?(IR::Convert) && ir.value.check
            assert_in(arith.range, arith_text(arith, value(arith.left), right), target.type)
          elsif arith.overflow
            overflow_asserts(arith, value(arith.left), right)
          end
          @out.statement("#{lvalue(target)} #{arith.op}= ", right, ';')
        else
          into(lvalue(target), ir.value, direct: target.is_a?(IR::LocalTarget) || target.is_a?(IR::FieldTarget))
        end
      end

      # `target op= operand`, also for an operation in a wider type converted to
      # the type of the target, as C computes it in that type.
      def compound(target, value)
        type = target.type
        if value.is_a?(IR::Convert) && type.is_a?(Types::Int) && type.max >= 0xFFFF_FFFF && value.value.is_a?(IR::Arith)
          arith = value.value
          return nil unless type.include?(range_of(arith.right))
        else
          arith = value
          return nil unless value.is_a?(IR::Arith) && value.type == type
        end
        return nil if hoists?(arith.right)

        same =
          case [target, arith.left]
          in [IR::LocalTarget, IR::LocalRef] then target.local.equal?(arith.left.local)
          in [IR::FieldTarget, IR::FieldRef] then target.field.name == arith.left.field.name
          else false
          end
        arith if same
      end

      def range_of(ir) = ir.respond_to?(:range) ? ir.range : ir.type.range

      def address_of(lvalue) = lvalue.start_with?('*') ? lvalue.delete_prefix('*') : "&#{lvalue}"

      # `direct`: whether a function can write its result at the address of
      # `lvalue` (an element of an array may move).
      def into(lvalue, ir, declare: nil, direct: true)
        case ir
        when IR::ArrayCache
          @out.line("#{c_value(declare)} #{lvalue};") if declare
          return array_cache_into(lvalue, ir)
        when IR::MapCache, IR::ArrayLiteral
          if declare || direct
            @out.line("#{c_value(declare)} #{lvalue} = #{c_zero(declare)};") if declare
            return ir.is_a?(IR::MapCache) ? cache_into(lvalue, ir) : array_literal_into(lvalue, ir)
          end
        when IR::CCall
          return c_call_into(ir, [[lvalue, declare]]) if ir.function.statements? && (declare || direct)
        when *NEW_ARRAYS
          return new_array_into(lvalue, ir) if declare
        when *Calls::DIRECT_CALLS, IR::SortedCopy
          if fallible_ir?(ir)
            if !direct && !declare
              temp = hoist(ir)
              @out.line("#{lvalue} = #{temp.flat};")
              return
            end
            if ir.is_a?(IR::SortedCopy)
              @out.line("#{c_value(declare)} #{lvalue} = #{c_zero(declare)};") if declare
              return sorted_copy_into(lvalue, ir)
            end

            @out.statement(declare ? "#{c_value(declare)} #{lvalue} = " : "#{lvalue} = ", fallible_call(ir), ';')
            return
          end
        when IR::NewInstance
          return new_instance_into(lvalue, ir) if declare
        when IR::CaseValue, IR::Choice
          if declare || hoists?(ir)
            @out.line("#{c_value(declare)} #{lvalue} = #{c_zero(declare)};") if declare
            return branch_into(lvalue, ir, direct || !declare.nil?)
          end
        when IR::Quantified
          quantified_into(lvalue, ir, declare: !declare.nil?)
          return
        end
        expr = value(ir)
        @out.statement(declare ? "#{c_value(declare)} #{lvalue} = " : "#{lvalue} = ", expr, ';')
      end

      def branch_into(lvalue, ir, direct)
        case ir
        when IR::Choice
          condition_line('if', value(ir.cond))
          @out.indented { into(lvalue, ir.then_value, direct:) }
          @out.line('} else {')
          @out.indented { into(lvalue, ir.else_value, direct:) }
          @out.line('}')
        when IR::CaseValue
          arms = ir.arms.map { |values, v| [values, -> { into(lvalue, v, direct:) }] }
          else_arm = ir.else_value && -> { into(lvalue, ir.else_value, direct:) }
          switch(ir.subject, arms, else_arm, exhaustive: ir.else_value.nil?)
        end
      end

      def hoists?(ir)
        found = false
        IR.walk(ir) do |node|
          found = true if node.is_a?(IR::AssignedIndex) || fallible_ir?(node) || node.is_a?(IR::Quantified) || node.is_a?(IR::CaseValue) ||
                          node.is_a?(IR::BsearchIndex) || (node.is_a?(IR::CCall) && node.function.statements?)
        end
        found
      end

      def lvalue(target)
        case target
        when IR::LocalTarget then target.local.c_name
        when IR::FieldTarget then "self->#{target.field.name}"
        when IR::InstanceFieldTarget then "#{deref(value(target.instance))}#{target.field.name}"
        when IR::ElementTarget
          array = deref(value(target.array))
          index = value(target.index).flat
          index = checked_index(array, index) if target.array.is_a?(IR::Variant) && target.array.record.is_a?(Types::ArrayTarget)
          "#{array}items[#{index}]"
        when IR::MemberTarget then "#{operand(value(target.base), PRIMARY)}.#{target.field}"
        end
      end
    end
  end
end
