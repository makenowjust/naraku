# frozen_string_literal: true

module Naraku
  class Compiler
    # Whether a node may match the empty string, taking every way the
    # matching may go (an assertion, `\K` and `(?~X)` may, and a class whose
    # set has the empty string; a back reference and a call may if the group
    # may). It is translated to C (tools/lib/kikyo/README.md).
    class Nullable # :nodoc:
      # @rbs @tree: Tree
      # @rbs @groups: Array[bool]
      # @rbs @nodes: Array[bool]

      #: (Tree tree) -> void
      def initialize(tree)
        @tree = tree
        # The groups (by their numbers, 0 for the whole pattern) that may
        # match the empty string: the least fixed point, from none.
        @groups = Array.new(tree.groups.size, false)
        @nodes = nodes_nullable
        @nodes = nodes_nullable while add_groups
      end

      # Whether the node at `index` may match the empty string.
      #
      #: (usize index) -> bool
      def nullable?(index) = @nodes[index]

      private

      # Adds the groups whose nodes may match the empty string to `@groups`;
      # whether it added one.
      #
      #: () -> bool
      def add_groups
        added = false
        @tree.groups.each_with_index do |index, num|
          next if @groups[num] || index == @tree.nodes.size || !@nodes[index]

          @groups[num] = true
          added = true
        end
        added
      end

      # Whether each node may match the empty string, the groups of `@groups`
      # being the ones that may: from the last node, so that the children of
      # a node come before it.
      #
      #: () -> Array[bool]
      def nodes_nullable
        nodes = @tree.nodes
        nullable = Array.new(nodes.size, false)
        nodes.size.times do |k|
          i = nodes.size - 1 - k
          node = nodes[i]
          nullable[i] =
            case node.type
            when :literal then node.buf_length.zero?
            when :char_class then node.has_empty_string
            when :keep, :assertion, :absence then true
            when :back_ref then node.capture_nums.any? { @groups[it] }
            when :call then @groups[node.capture_num]
            when :quantifier then node.lower_bound.zero? || all_children?(nullable, i)
            when :capture, :group, :atomic, :concat then all_children?(nullable, i)
            # A branch that is not written matches the empty string.
            when :conditional then num_children(i) < 2 || any_child?(nullable, i)
            when :alt then any_child?(nullable, i)
            else false
            end
        end
        nullable
      end

      # Whether all the children of the node at `index` may match the empty
      # string, by `nullable` (as a child that is not written does).
      #
      #: (Array[bool] nullable, usize index) -> bool
      def all_children?(nullable, index)
        child = index + 1
        while child < @tree.nodes[index].subtree_end
          return false unless nullable[child]

          child = @tree.nodes[child].subtree_end
        end
        true
      end

      # Whether a child of the node at `index` may match the empty string, by
      # `nullable`.
      #
      #: (Array[bool] nullable, usize index) -> bool
      def any_child?(nullable, index)
        child = index + 1
        while child < @tree.nodes[index].subtree_end
          return true if nullable[child]

          child = @tree.nodes[child].subtree_end
        end
        false
      end

      #: (usize index) -> usize
      def num_children(index)
        count = 0 #: usize
        child = index + 1
        while child < @tree.nodes[index].subtree_end
          count += 1
          child = @tree.nodes[child].subtree_end
        end
        count
      end
    end
  end
end
