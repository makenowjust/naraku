# frozen_string_literal: true

module Kikyo
  class Checker
    module Loops
      private

      def while_statement(node)
        if node.begin_modifier?
          block = node.statements.body.fetch(0)
          if block.rescue_clause || block.else_clause || block.ensure_clause
            raise error(block, 'a post-test loop cannot contain rescue, else or ensure clauses')
          end

          # The first iteration has no facts from the condition. Its locals
          # are already in scope when the predicate is evaluated.
          statements = in_loop { body(block.statements) }
        end
        cond = condition(node.predicate)
        cond = IR::Not.new(cond, node) if node.is_a?(Prism::UntilNode)
        statements ||= in_loop { narrowed(facts_of(cond)) { body(node.statements) } }
        IR::While.new(cond, statements, node.begin_modifier?, node)
      end

      def in_loop
        @loops += 1
        yield
      ensure
        @loops -= 1
      end

      # A reference tuple has a fixed length. Its identity-based uniq!
      # can only succeed when it leaves the shape unchanged.
      def tuple_unique_checks(node)
        block = node.block
        unless node.receiver.is_a?(Prism::LocalVariableReadNode) && block.is_a?(Prism::BlockNode) && !node.arguments && !node.safe_navigation?
          raise error(node, 'uniq! requires a reference tuple local and an object_id block')
        end

        params = block_params(block)
        body = statements_of(block.body)
        call = body.first
        unless params.one? && body.one? && call.is_a?(Prism::CallNode) && call.name == :object_id && !call.arguments &&
               !call.block && call.receiver.is_a?(Prism::LocalVariableReadNode) && call.receiver.name == params.first && call.receiver.depth.zero?
          raise error(node, 'expected uniq! { |item| item.object_id }')
        end

        tuple = expression(node.receiver)
        raise error(node, 'uniq! needs a fixed reference tuple') unless tuple.type.is_a?(Types::Instance) && tuple.type.klass.kind == :reference_tuple

        fields = tuple.type.klass.fields.values
        ints, refs = fields.partition { it.type.is_a?(Types::Int) && !it.type.wide? }
        raise error(node, 'identity checks require 32-bit integers and at most one array') unless refs.size <= 1 && refs.all? { it.type.is_a?(Types::Array) }

        ints.combination(2).map do |a, b|
          left = IR::InstanceField.new(tuple, a, node)
          right = IR::InstanceField.new(tuple, b, node)
          IR::If.new(compare(:==, left, right, node), [IR::RaiseInternal.new(node)], [], node)
        end
      end

      def loop_statement(node)
        block = node.block
        raise error(node, 'a block of the subset is a literal block') unless block.is_a?(Prism::BlockNode)

        if %i[each step].include?(node.name) && (sequence = integer_sequence(node))
          count = int_literal(sequence.size, Types::USIZE, node)
          return in_block(block) do |params|
            index = sequence_param(params, sequence, node)
            IR::Times.new(count, index, body(block.body), node, sequence)
          end
        end

        case node.name
        when :loop
          raise error(node, 'loop takes no arguments') if node.receiver || node.arguments

          IR::Loop.new(in_block(block) { |_| body(block.body) }, node)
        when :each, :each_with_index, :each_key, :each_value then each_loop(node, block)
        when :times
          count = value(node.receiver, Types::USIZE)
          in_block(block) do |params|
            raise error(node, 'times gives one index') if params.size > 1

            index = params[0]&.then { declare_param(it, Types::USIZE) }
            IR::Times.new(count, index, body(block.body), node, nil)
          end
        else raise error(node, "a call with a block out of the subset: #{node.name} (the blocks are of each, each_with_index, times and loop)")
        end
      end

      # Keep the progression as metadata. Its length controls iteration,
      # independently of writes to the block parameter.
      def integer_sequence(node)
        source = node.name == :step ? node : node.receiver
        return if !source || node.safe_navigation?

        while source.is_a?(Prism::ParenthesesNode)
          parts = statements_of(source.body)
          return unless parts.one?

          source = parts.first
        end
        case source
        when Prism::RangeNode
          first = source.left
          last = source.right
          stride = nil
        when Prism::CallNode
          return unless source.name == :step && source.receiver && !source.safe_navigation?
          return if source != node && source.block

          args = source.arguments&.arguments || []
          raise error(source, 'step takes an end and an optional stride') unless (1..2).cover?(args.size)

          first = source.receiver
          last, stride = args
        else return
        end
        raise error(node, "#{node.name} takes no arguments") if source != node && node.arguments
        if block_given? && source.is_a?(Prism::RangeNode) && source.exclude_end? &&
           first.is_a?(Prism::IntegerNode) && first.value.zero? && last && !last.is_a?(Prism::IntegerNode)
          return yield last
        end
        unless first.is_a?(Prism::IntegerNode) && last.is_a?(Prism::IntegerNode) && (!stride || stride.is_a?(Prism::IntegerNode))
          raise error(source, 'integer iteration needs literal endpoints and stride')
        end

        step = stride&.value || 1
        raise error(source, 'step cannot be zero') if step.zero?
        unless [first.value, last.value, step].all? { it.between?(-(1 << 31), (1 << 32) - 1) }
          raise error(source, 'integer iteration needs 32-bit bounds and stride')
        end

        exclusive = source.is_a?(Prism::RangeNode) && source.exclude_end?
        Range.new(first.value, last.value, exclusive).step(step)
      end

      def sequence_literal(node, type)
        sequence = case node
                   when Prism::IntegerNode then node.value.step(node.value)
                   when Prism::RangeNode
                     raise error(node, 'expected literal range bounds') unless node.left.is_a?(Prism::IntegerNode) && node.right.is_a?(Prism::IntegerNode)

                     Range.new(node.left.value, node.right.value, node.exclude_end?).step(1)
                   else integer_sequence(node) or raise error(node, 'expected a finite integer step')
                   end
        compose_sequence(sequence, type, node)
      end

      def compose_sequence(sequence, type, node)
        values = [sequence.begin, sequence.step, sequence.size]
        IR::Compose.new(type, values.zip(type.types).map { |v, t| int_literal(v, t, node) }, node)
      end

      def sequence_param(params, sequence, node)
        raise error(node, 'integer iteration yields one integer') if params.size > 1 || params.first.is_a?(::Array)

        type = [sequence.begin, sequence.end].min.negative? ? :i64 : :u32
        declare_param(params.first, Types::INTS.fetch(type))
      end

      def each_loop(node, block)
        array = expression(node.receiver)
        return each_entry(node, block, array) if array.type.is_a?(Types::Map) && node.name != :each_with_index

        iterable = array.type.is_a?(Types::Array) || array.type.is_a?(Types::Sequence)
        raise error(node, "#{node.name} of #{array.type}") unless iterable && node.name != :each_key

        in_block(block) do |params|
          index_param = node.name == :each_with_index ? params.pop : nil
          locals = element_locals(node, params, array.type.elem)
          index = index_param && declare_param(index_param, Types::USIZE)
          IR::Each.new(array, locals, index, body(block.body), node)
        end
      end

      def each_entry(node, block, map)
        in_block(block) do |params|
          params = params.first if params.size == 1 && params.first.is_a?(::Array)
          params = [*params, nil] if node.name == :each_key && params.size <= 1
          params = [nil, *params] if node.name == :each_value && params.size <= 1
          raise error(node, 'the block of each of a Hash takes the key and the value: |key, value|') unless params.size == 2

          locals = params.zip([map.type.key, map.type.value]).map { |name, type| name && declare_param(name, type) }
          IR::Each.new(map, locals, nil, body(block.body), node)
        end
      end

      def in_block(block)
        @scopes.push({})
        @loops += 1
        yield block_params(block)
      ensure
        @loops -= 1
        @scopes.pop
      end

      def block_params(block)
        case (params = block.parameters)
        when nil then []
        when Prism::ItParametersNode then [:it]
        when Prism::NumberedParametersNode then raise error(block, 'the numbered parameters are out of the subset (use it)')
        when Prism::BlockParametersNode
          list = params.parameters
          return [] unless list

          list.requireds.map do |param|
            case param
            when Prism::RequiredParameterNode then param.name.start_with?('_') ? nil : param.name
            when Prism::MultiTargetNode
              param.lefts.map { it.is_a?(Prism::RequiredParameterNode) && !it.name.start_with?('_') ? it.name : nil }
            else raise error(block, "a parameter of a block out of the subset: #{param.type}")
            end
          end
        end
      end

      def declare_param(name, type)
        return nil if name.nil?

        declare(name, type).tap { it.c_name = @it_name if name == :it }
      end
    end
  end
end
