# frozen_string_literal: true

module Naraku
  class Compiler
    # Whether a node may match the empty string, taking every way the
    # matching may go.
    # @nodoc
    class Nullable
      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @groups: Array[usize]
      # @rbs @nullable_groups: Array[bool]
      # @rbs @nullable_nodes: Array[bool]
      # @rbs @reads_groups: bool

      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups) -> void
      def initialize(nodes, groups)
        @nodes = nodes
        @groups = groups
        # The least fixed point, from no groups.
        @nullable_groups = Array.new(groups.size, false)
        @reads_groups = false
        @nullable_nodes = nodes_nullable
        add_groups if @reads_groups
      end

      #: (usize index) -> bool
      def nullable?(index) = @nullable_nodes[index]

      private

      # Each node becomes nullable once, so that it takes a time linear in the
      # nodes and the references.
      #
      #: () -> void
      def add_groups
        nodes = @nodes
        nullable = @nullable_nodes
        parents = Array.new(nodes.size, nodes.size) #: Array[usize]
        # The children that are still to become nullable to make the node so;
        # more than the children for a node that they do not.
        left = Array.new(nodes.size, 0) #: Array[usize]
        readers = [] #: Array[Array[usize]]
        @groups.size.times { readers << [] }
        nodes.each_with_index do |node, i|
          count = 0 #: usize
          child = i + 1
          while child < node[:subtree_end]
            parents[child] = i
            count += 1 unless nullable[child]
            child = nodes[child][:subtree_end]
          end
          left[i] =
            case node[:type]
            when C::NODE_TYPE_QUANTIFIER, C::NODE_TYPE_CAPTURE, C::NODE_TYPE_GROUP, C::NODE_TYPE_ATOMIC, C::NODE_TYPE_CONCAT then count
            when C::NODE_TYPE_CONDITIONAL, C::NODE_TYPE_ALT then 1
            else nodes.size
            end
          readers[node[:capture_num]] << i if node[:type] == C::NODE_TYPE_CALL
          node[:capture_nums].each { readers[it] << i } if node[:type] == C::NODE_TYPE_BACK_REF
        end
        pending = [] #: Array[usize]
        @groups.each_with_index { |index, num| add_group(num, readers, pending) if index < nodes.size && nullable[index] }
        until pending.empty?
          i = pending.pop
          add_group(0, readers, pending) if i.zero?
          add_group(nodes[i][:capture_num], readers, pending) if nodes[i][:type] == C::NODE_TYPE_CAPTURE
          parent = parents[i]
          next if parent == nodes.size || nullable[parent]

          left[parent] -= 1
          next unless left[parent].zero?

          nullable[parent] = true
          pending << parent
        end
      end

      #: (usize num, Array[Array[usize]] readers, Array[usize] pending) -> void
      def add_group(num, readers, pending)
        return if @nullable_groups[num]

        @nullable_groups[num] = true
        readers[num].each do |reader|
          next if @nullable_nodes[reader]

          @nullable_nodes[reader] = true
          pending << reader
        end
      end

      # From the last node, so that the children of a node come before it.
      #
      #: () -> Array[bool]
      def nodes_nullable
        nodes = @nodes
        nullable = Array.new(nodes.size, false)
        nodes.size.times do |k|
          i = nodes.size - 1 - k
          node = nodes[i]
          @reads_groups = true if node[:type] == C::NODE_TYPE_BACK_REF || node[:type] == C::NODE_TYPE_CALL # rubocop:disable Style/MultipleComparison
          nullable[i] =
            case node[:type]
            when C::NODE_TYPE_LITERAL then node[:buf].empty?
            when C::NODE_TYPE_CHAR_CLASS then node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_EMPTY_STRING)
            when C::NODE_TYPE_KEEP, C::NODE_TYPE_ASSERTION, C::NODE_TYPE_ABSENCE then true
            when C::NODE_TYPE_BACK_REF then node[:capture_nums].any? { @nullable_groups[it] }
            when C::NODE_TYPE_CALL then @nullable_groups[node[:capture_num]]
            when C::NODE_TYPE_QUANTIFIER then node[:lower_bound].zero? || all_children?(nullable, i)
            when C::NODE_TYPE_CAPTURE, C::NODE_TYPE_GROUP, C::NODE_TYPE_ATOMIC, C::NODE_TYPE_CONCAT then all_children?(nullable, i)
            # A branch that is not written matches the empty string.
            when C::NODE_TYPE_CONDITIONAL then num_children(i) < 2 || any_child?(nullable, i)
            when C::NODE_TYPE_ALT then any_child?(nullable, i)
            else false
            end
        end
        nullable
      end

      #: (Array[bool] nullable, usize index) -> bool
      def all_children?(nullable, index)
        child = index + 1
        while child < @nodes[index][:subtree_end]
          return false unless nullable[child]

          child = @nodes[child][:subtree_end]
        end
        true
      end

      #: (Array[bool] nullable, usize index) -> bool
      def any_child?(nullable, index)
        child = index + 1
        while child < @nodes[index][:subtree_end]
          return true if nullable[child]

          child = @nodes[child][:subtree_end]
        end
        false
      end

      #: (usize index) -> usize
      def num_children(index)
        count = 0 #: usize
        child = index + 1
        while child < @nodes[index][:subtree_end]
          count += 1
          child = @nodes[child][:subtree_end]
        end
        count
      end
    end
  end
end
