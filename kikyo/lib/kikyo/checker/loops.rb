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

      def loop_statement(node)
        block = node.block
        raise error(node, 'a block of the subset is a literal block') unless block.is_a?(Prism::BlockNode)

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
            IR::Times.new(count, index, body(block.body), node)
          end
        else raise error(node, "a call with a block out of the subset: #{node.name} (the blocks are of each, each_with_index, times and loop)")
        end
      end

      def each_loop(node, block)
        array = expression(node.receiver)
        return each_entry(node, block, array) if array.type.is_a?(Types::Map) && node.name != :each_with_index
        raise error(node, "#{node.name} of #{array.type}") unless array.type.is_a?(Types::Array) && node.name != :each_key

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
