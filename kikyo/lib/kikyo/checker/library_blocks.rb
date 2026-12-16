# frozen_string_literal: true

require_relative '../ir'

module Kikyo
  class Checker
    module LibraryBlocks
      # The expressions that make a new array, which `freeze` takes.
      NEW_ARRAYS = [IR::NewArray, IR::ArrayLiteral, IR::FilledArray, IR::DupArray, IR::Slice, IR::Concat, IR::SortedCopy,
                    IR::Uniq, IR::Flatten, IR::MapArray, IR::BlockArray, IR::CArrayField].freeze

      private

      def array_new?(node) = node.name == :new && constant_name(node.receiver) == %w[Array]

      def freeze(node, expected)
        array = expression(node.receiver, Types.thawed(expected))
        raise error(node, 'cannot freeze caller-owned bounded storage') if array.type.is_a?(Types::Bounded)

        # C does not change a shared value of another type either.
        return array unless array.type.is_a?(Types::Array)
        unless NEW_ARRAYS.any? { array.is_a?(it) }
          raise error(node, 'freeze of the subset is of an expression that makes a new array (dup, map, Array.new, a literal, ...)')
        end

        IR::Freeze.new(array, Types::FrozenArray.new(array.type.elem), node)
      end

      def mutable(array, name, node)
        raise error(node, "#{name} of a frozen array") if array.type.is_a?(Types::FrozenArray)

        if array.type.is_a?(Types::Array) && (elem = array.type.elem).is_a?(Types::Record) && elem.extern
          @program.changed_records[elem.c] = true
        end

        array
      end

      def map_array(array, args, node, expected)
        raise error(node, 'map takes no arguments') unless args.empty?

        type = expected.is_a?(Types::Array) ? Types.thawed(expected) : nil
        item_block(node) do |params|
          locals = element_locals(node, params, array.type.elem)
          body, item, type = block_item(node, type)
          IR::MapArray.new(array, locals, body, item, type, node)
        end
      end

      def block_array(args, node, expected, sequence = nil)
        raise error(node, 'Array.new with a block takes the size') unless sequence || args.size == 1

        size = sequence ? int_literal(sequence.size, Types::USIZE, node) : value(args[0], Types::USIZE)
        type = expected.is_a?(Types::Array) ? Types.thawed(expected) : nil
        item_block(node) do |params|
          raise error(node, 'the block of Array.new takes the index') unless params.size <= 1 && !params[0].is_a?(::Array)

          index = sequence ? sequence_param(params, sequence, node) : declare_param(params[0], Types::USIZE)
          body, item, type = block_item(node, type)
          IR::BlockArray.new(size, index, body, item, type, node, sequence)
        end
      end

      # The block of `map` or `Array.new`, which is a loop whose turns give the
      # items, and so has no `break` or `next` of its own.
      def item_block(node)
        block = node.block
        raise error(node, "#{node.name} of the subset takes a literal block") unless block.is_a?(Prism::BlockNode)

        @scopes.push({})
        @loops += 1
        floor = @loop_floor
        @loop_floor = @loops
        yield block_params(block)
      ensure
        if block.is_a?(Prism::BlockNode)
          @loop_floor = floor
          @loops -= 1
          @scopes.pop
        end
      end

      # The statements of the block, and its last expression, the item.
      def block_item(node, type)
        stmts = statements_of(node.block.body)
        raise error(node, "the block of #{node.name} gives an item") if stmts.empty?

        item = nil
        body = statement_list(stmts) do |stmt, last|
          next statement(stmt) unless last

          item = type ? value(stmt, type.elem) : expression(stmt)
          []
        end
        raise error(node, "the items of #{node.name} need their type from where it goes") if item.type.is_a?(Types::Literal)

        [body, item, type || Types::Array.new(item.type)]
      end

      def identity_key(elem, node)
        @scopes.push({})
        param = declare_param(:it, elem)
        IR::Block.new([param], elem, IR::SortKey.new([IR::LocalRef.new(param, node)], node), [], node)
      ensure
        @scopes.pop
      end

      def sort_block(node, elem)
        function_block(node, elem) do |stmt, ir|
          values = stmt.is_a?(Prism::ArrayNode) ? stmt.elements.map { sort_key_value(expression(it), it) } : [sort_key_value(ir || expression(stmt), node)]
          IR::SortKey.new(values, node)
        end
      end

      # Only integers, which Ruby compares as C does.
      def sort_key_value(ir, node)
        ir = coerce_int(ir, node)
        raise error(node, "a key of sort_by is an integer or an array literal of integers, not #{ir.type}") unless ir.type.is_a?(Types::Int)

        ir
      end

      def bsearch_index(call_node, fallback_node, node)
        raise error(call_node, 'bsearch_index is of an array') unless call_node.receiver
        raise error(call_node, 'bsearch_index takes no arguments') if call_node.arguments
        raise error(call_node, '&. is out of the subset') if call_node.safe_navigation?

        array = expression(call_node.receiver)
        raise error(call_node, "bsearch_index of #{array.type}") unless array.type.is_a?(Types::Array)

        block = function_block(call_node, array.type.elem) { |stmt, ir| coerce(ir || expression(stmt, Types::BOOL), Types::BOOL, call_node) }
        IR::BsearchIndex.new(array, block, value(fallback_node, Types::USIZE), Types::USIZE.range, node)
      end

      def function_block(node, elem)
        block = node.block
        start = @locals.size
        @scopes.push({})
        case block
        when Prism::BlockArgumentNode
          raise error(node, "the block of #{node.name} is a literal block or &:name") unless block.expression.is_a?(Prism::SymbolNode)

          param = declare_param(:it, elem)
          params = [param]
          body = yield nil, receiver_call(IR::LocalRef.new(param, block), block.expression.unescaped.to_sym, [], block)
        when Prism::BlockNode
          params = element_locals(node, block_params(block), elem)
          stmts = statements_of(block.body)
          raise error(node, "the block of #{node.name} is one expression") unless stmts.size == 1

          body = yield stmts[0], nil
        else raise error(node, "#{node.name} takes a block")
        end
        IR::Block.new(params, elem, body, captures(body, @locals[start..]), block)
      ensure
        @scopes.pop
      end

      def captures(body, internal)
        found = []
        IR.walk(body) do |ir|
          next unless ir.is_a?(IR::LocalRef)
          next if internal.any? { it.equal?(ir.local) } || found.any? { it.equal?(ir.local) }

          found << ir.local
        end
        found
      end

      def element_locals(node, params, elem)
        params = params.first if params.size == 1 && params.first.is_a?(::Array)
        return [params.first && declare_param(params.first, elem)] unless params.size > 1

        range_by_first_and_last(elem, node)
        raise error(node, "the element #{elem} is not a tuple of #{params.size}") unless elem.is_a?(Types::Tuple) && elem.fields.size == params.size

        params.zip(elem.types).map { |name, type| name && declare_param(name, type) }
      end
    end
  end
end
