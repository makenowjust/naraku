# frozen_string_literal: true

module Kikyo
  class Checker
    module Branches
      private

      def if_statement(node)
        cond = condition(node.predicate)
        then_body = nil_field?(node.predicate) ? [] : narrowed(facts_of(cond)) { body(node.statements) }
        else_body =
          narrowed(false_facts_of(cond)) do
            case node.subsequent
            when nil then []
            when Prism::ElseNode then body(node.subsequent.statements)
            else [if_statement(node.subsequent)]
            end
          end
        IR::If.new(cond, then_body, else_body, node)
      end

      def ternary?(node) = node.is_a?(Prism::IfNode) && node.if_keyword_loc.nil?

      def case_statement(node)
        subject, arms = case_arms(node) { body(it) }
        else_body = node.else_clause ? body(node.else_clause.statements) : []
        IR::Case.new(subject, arms, else_body, node)
      end

      def case_arms(node)
        raise error(node, 'a case of the subset has a subject') unless node.predicate

        subject = expression(node.predicate)
        return class_arms(node, subject) { yield it } if union_of(subject.type)
        unless subject.type.is_a?(Types::Enum) || subject.type.is_a?(Types::Int)
          raise error(node, "a case of the subset is of an enum, an integer or a union: #{subject.type}")
        end

        seen = []
        arms = node.conditions.map do |when_node|
          raise error(when_node, 'a case of the subset has when') unless when_node.is_a?(Prism::WhenNode)

          values = when_node.conditions.map { value(it, subject.type) }
          values.each do |v|
            key = if v.respond_to?(:symbol) then v.symbol
                  elsif v.is_a?(IR::ConstRef) then v.const.value
                  else v.value
                  end
            raise error(when_node, "#{key} is in two arms") if seen.include?(key)

            seen << key
          end
          [values, yield(when_node.statements)]
        end
        [subject, arms]
      end

      def exhaustive?(subject, arms) = IR.exhaustive?(subject, arms)
    end
  end
end
