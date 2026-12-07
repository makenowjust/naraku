# frozen_string_literal: true

require_relative 'ir'
require_relative 'types'

module Kikyo
  # The blocks of `sort_by` and `bsearch_index` for `Checker`: each a C
  # function of its own, which the runtime calls.
  module LibraryBlocks
    private

    # The block of `sort` of integers: that of `sort_by { it }`.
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

    # A value of the key of `sort_by`: an integer, which Ruby compares as C
    # does.
    def sort_key_value(ir, node)
      ir = coerce_int(ir, node)
      raise error(node, "a key of sort_by is an integer or an array literal of integers, not #{ir.type}") unless ir.type.is_a?(Types::Int)

      ir
    end

    # `array.bsearch_index { |x| cond } || fallback`.
    def bsearch_index(call_node, fallback_node, node)
      raise error(call_node, 'bsearch_index is of an array') unless call_node.receiver
      raise error(call_node, 'bsearch_index takes no arguments') if call_node.arguments
      raise error(call_node, '&. is out of the subset') if call_node.safe_navigation?

      array = expression(call_node.receiver)
      raise error(call_node, "bsearch_index of #{array.type}") unless array.type.is_a?(Types::Array)

      block = function_block(call_node, array.type.elem) { |stmt, ir| coerce(ir || expression(stmt, Types::BOOL), Types::BOOL, call_node) }
      IR::BsearchIndex.new(array, block, value(fallback_node, Types::USIZE), Types::USIZE.range, node)
    end

    # The block of a method of `BLOCK_FUNCTIONS`, a C function of its own: a
    # literal block of one expression, or `&:name`. The locals of the method
    # that it reads are its captures.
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

    # The locals that `body` reads but those declared in it.
    def captures(body, internal)
      found = []
      IR.walk(body) do |ir|
        next unless ir.is_a?(IR::LocalRef)
        next if internal.any? { it.equal?(ir.local) } || found.any? { it.equal?(ir.local) }

        found << ir.local
      end
      found
    end

    # The locals of the element `elem` of a block: one, or one per field of a
    # tuple, nil for `_`.
    def element_locals(node, params, elem)
      params = params.first if params.size == 1 && params.first.is_a?(::Array)
      return [params.first && declare_param(params.first, elem)] unless params.size > 1

      range_by_first_and_last(elem, node)
      raise error(node, "the element #{elem} is not a tuple of #{params.size}") unless elem.is_a?(Types::Tuple) && elem.fields.size == params.size

      params.zip(elem.types).map { |name, type| name && declare_param(name, type) }
    end
  end
end
