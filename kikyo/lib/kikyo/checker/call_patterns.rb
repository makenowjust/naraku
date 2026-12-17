# frozen_string_literal: true

module Kikyo
  class Checker
    module CallPatterns
      QUANTIFIERS = { any?: :any, all?: :all, none?: :none }.freeze
      BLOCK_FUNCTIONS = %i[sort_by sort_by! bsearch_index].freeze

      private

      def check_call_shape(node)
        if node.block && !QUANTIFIERS.key?(node.name) && !BLOCK_FUNCTIONS.include?(node.name) && node.name != :map && !array_new?(node)
          raise error(node, "a block of #{node.name} out of the subset (blocks are of the statements of loops)")
        end
        raise error(node, '&. is out of the subset') if node.safe_navigation?
      end

      # These calls need the original syntax or the expected result type
      # before the receiver can be checked as an independent expression.
      def call_pattern(node, args, expected)
        receiver = node.receiver
        case node.name
        when :method
          return bound_method(node, args, expected) if expected.is_a?(Types::Union) && expected.methods?
        when :to_a then return regroup_array(node, receiver) if args.empty?
        when :* then return repeated_array(node, args.first, expected) if args.one?
        when :map
          if receiver.is_a?(Prism::ArrayNode) && receiver.elements.all?(Prism::IntegerNode)
            return map_array(value(receiver, Types::Array.new(Types::I64)), args, node, expected)
          end

          sequence = integer_sequence(node) { |size| return block_array([size], node, expected) }
          return block_array(args, node, expected, sequence) if sequence
        when :step then return sequence_literal(node, expected) if expected.is_a?(Types::Sequence)
        when :compare_by_identity then return identity_literal(node, expected) if receiver.is_a?(Prism::HashNode)
        when :! then return unary_not(node) if receiver
        when :max, :min then return min_max(node, args, expected) if receiver.is_a?(Prism::ArrayNode)
        when *QUANTIFIERS.keys
          return quantified(items(receiver), node.name, node) if receiver.is_a?(Prism::ArrayNode)

          sequence = integer_sequence(node)
          return quantified(compose_sequence(sequence, @program.sequence_type, receiver), node.name, node) if sequence
        when :<< then return bits_bit(node, args, expected) if receiver && expected.is_a?(Types::Bits)
        when :count then return bits_count(node) if binary_digits?(receiver)
        end
        nil
      end

      # rows.flatten.each_slice(width).to_a
      def regroup_array(node, each)
        return unless each.is_a?(Prism::CallNode) && each.name == :each_slice && !each.block && !each.safe_navigation?

        width = each.arguments&.arguments
        return unless width&.one? && width.first.is_a?(Prism::IntegerNode) && width.first.value.positive?

        flat = each.receiver
        return unless flat.is_a?(Prism::CallNode) && flat.name == :flatten && flat.receiver && !flat.arguments && !flat.block && !flat.safe_navigation?

        array = expression(flat.receiver)
        return unless array.type.is_a?(Types::Array) && array.type.elem.is_a?(Types::Array) && array.type.elem.elem.is_a?(Types::Int)

        IR::Flatten.new(array, Types.thawed(array.type), node, width.first.value)
      end

      def repeated_array(node, count, expected)
        return unless node.receiver.is_a?(Prism::ArrayNode) && node.receiver.elements.one?

        item = node.receiver.elements.first
        if expected.is_a?(Types::Lookup) && expected.handler_table? && item.is_a?(Prism::NilNode)
          return IR::NewArray.new(expected, value(count, Types::USIZE), node)
        end
        return unless expected.is_a?(Types::Array)

        IR::FilledArray.new(Types.thawed(expected), value(count, Types::USIZE), value(item, expected.elem), node)
      end

      def identity_literal(node, expected)
        unless expected.is_a?(Types::Lookup) && expected.identity? && node.receiver.elements.empty? && !node.arguments
          raise error(node, '{}.compare_by_identity needs an identity hash type')
        end

        IR::NewMap.new(type: expected, node:)
      end

      def min_max(node, args, expected)
        elements = node.receiver.elements
        raise error(node, "[a, b].#{node.name} of the subset has two values") unless elements.size == 2 && args.empty?

        left = expression(elements[0], expected)
        right = expression(elements[1], operand_type(left) || (left.type.is_a?(Types::Int) ? left.type : expected))
        left = expression(elements[0], right.type) if left.type.is_a?(Types::Literal) && right.type.is_a?(Types::Int)
        type = common_type(left, right, node)
        lr = range_of(coerce(left, type, node))
        rr = range_of(coerce(right, type, node))
        range = node.name == :max ? [lr.begin, rr.begin].max..[lr.end, rr.end].max : [lr.begin, rr.begin].min..[lr.end, rr.end].min
        IR::MinMax.new(node.name, coerce(left, type, node), coerce(right, type, node), type, range, node)
      end
    end
  end
end
