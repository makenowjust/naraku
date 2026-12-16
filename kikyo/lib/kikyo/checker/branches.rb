# frozen_string_literal: true

module Kikyo
  class Checker
    module Branches
      private

      # In `if ready && (x = lookup)`, the assignment belongs inside the
      # short-circuit branch. The inner test narrows x for the body only.
      def conditional_assignment(node)
        cond = node.predicate
        return if node.subsequent || !cond.is_a?(Prism::AndNode) || !cond.right.is_a?(Prism::ParenthesesNode)

        statements = statements_of(cond.right.body)
        write = statements.first
        return unless statements.one? && write.is_a?(Prism::LocalVariableWriteNode)

        left = condition(cond.left)
        arm = narrowed(facts_of(left)) do
          assignment = local_write(write)
          ref = assigned_value(assignment)
          raise error(write, 'conditional assignment needs an optional value') unless ref.type.is_a?(Types::Optional)

          test = IR::Present.new(ref, write)
          [assignment, IR::If.new(test, guarded_body(test, node.statements), [], node)]
        end
        [IR::If.new(left, arm, [], node)]
      end

      def disabled_branch?(predicate)
        predicate.is_a?(Prism::FalseNode) || nil_field?(predicate)
      end

      # A configuration getter that returns a single integer literal
      # can disable a branch. Keep the condition itself for side effects.
      def false_comparison?(cond)
        return false unless cond.is_a?(IR::Compare) && cond.right.is_a?(IR::IntLit)

        call = cond.left
        return false unless call.is_a?(IR::Call) && call.args.empty? && call.type.is_a?(Types::Int)
        return false unless call.callee.node.is_a?(Prism::DefNode)

        body = call.callee.node.body
        return false unless body.is_a?(Prism::StatementsNode) && body.body.one?

        literal = body.body.first
        return false unless literal.is_a?(Prism::IntegerNode) && call.type.range.cover?(literal.value)

        !literal.value.public_send(cond.op, cond.right.value)
      end

      def if_statement(node)
        cond = condition(node.predicate)
        disabled = disabled_branch?(node.predicate) || false_comparison?(cond)
        then_body = disabled ? [] : guarded_body(cond, node.statements)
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

      # A guarded receiver stays present through pure local calculations
      # and a side-effect-free condition. Stop at the first call or write.
      def guarded_receiver(field, statements)
        stable = true
        statement_list(statements_of(statements)) do |node, _|
          next statement(node) unless stable

          stable = false
          if node.is_a?(Prism::IfNode) && !node.subsequent && !disabled_branch?(node.predicate)
            test = condition(node.predicate)
            arm = narrowed(facts_of(test)) do
              pure_guard?(test) ? guarded_receiver(field, node.statements) : body(node.statements)
            end
            [IR::If.new(test, arm, [], node)]
          elsif node.is_a?(Prism::CallNode) && node.receiver.is_a?(Prism::InstanceVariableReadNode) && node.receiver.name == field.node.name
            guarded_call(node)
          else
            writes = statement(node)
            stable = writes.all? { it.is_a?(IR::Assign) && it.target.is_a?(IR::LocalTarget) && pure_guard?(it.value) }
            writes
          end
        end
      end

      def pure_guard?(expr)
        IR.walk(expr) { |ir| return false unless IR::IN_PLACE.include?(ir.class) || ir.is_a?(IR::IntBit) || ir.is_a?(IR::Bitwise) }
        true
      end

      def guarded_call(node)
        previous = @guarded_read
        @guarded_read = node.receiver
        statement(node)
      ensure
        @guarded_read = previous
      end

      # Only the initial tests of a guarded field are stable. Following an
      # integer comparison into its else branch cannot call Ruby or write self.
      def guarded_body(cond, statements)
        previous = @guarded_tests
        if cond.is_a?(IR::Present) && cond.value.is_a?(IR::FieldRef) &&
           (cond.value.type.inner.is_a?(Types::Instance) || @program.host_methods.key?(cond.value.type.inner))
          return guarded_receiver(cond.value, statements)
        end

        if cond.is_a?(IR::Present) && cond.value.is_a?(IR::FieldRef) && cond.value.type.inner.is_a?(Types::Int)
          @guarded_tests = (previous || []).dup
          branch = statements&.body&.first
          while branch.is_a?(Prism::IfNode) || branch.is_a?(Prism::CaseNode)
            test = branch.predicate
            if branch.is_a?(Prism::CaseNode)
              @guarded_tests << test if test.is_a?(Prism::InstanceVariableReadNode) && test.name == cond.value.node.name
              break
            end
            break unless test.is_a?(Prism::CallNode) && Operators::COMPARE_OPS.include?(test.name) && !test.block &&
                         test.arguments&.arguments&.one? && test.arguments.arguments.first.is_a?(Prism::IntegerNode)
            break unless test.receiver.is_a?(Prism::InstanceVariableReadNode) && test.receiver.name == cond.value.node.name

            @guarded_tests << test.receiver
            branch = branch.subsequent
            branch = branch.statements&.body&.first if branch.is_a?(Prism::ElseNode)
          end
        end
        narrowed(facts_of(cond)) { body(statements) }
      ensure
        @guarded_tests = previous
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
