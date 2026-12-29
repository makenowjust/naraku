# frozen_string_literal: true

module Naraku
  class Compiler
    # @nodoc
    module FlatNodes
      # A group this small in a subroutine is read in place, not called, as a
      # call takes a frame on the stack.
      MAX_NESTED_GROUP_NODES = 16 #: usize

      module_function

      # The index of the group of each number; `nodes.size` for a number of no capture.
      #
      #: (Array[Runtime::flat_node_t] nodes) -> Array[usize]
      def groups_of(nodes)
        num_groups = 1 #: usize
        nodes.each { num_groups = it[:capture_num] + 1 if it[:type] == C::NODE_TYPE_CAPTURE && it[:capture_num] >= num_groups }
        groups = Array.new(num_groups, nodes.size)
        groups[0] = 0
        nodes.each_with_index { |node, i| groups[node[:capture_num]] = i if node[:type] == C::NODE_TYPE_CAPTURE }
        groups
      end

      #: (Runtime::flat_node_t node) -> u32?
      def upper_bound(node) = node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_UPPER_BOUND) ? node[:upper_bound] : nil

      #: (Array[Runtime::flat_node_t] nodes, usize index) -> usize
      def num_children(nodes, index)
        count = 0 #: usize
        child = index + 1
        while child < nodes[index][:subtree_end]
          count += 1
          child = nodes[child][:subtree_end]
        end
        count
      end

      #: (Array[Runtime::flat_node_t] nodes, usize index, Array[bool] values) -> bool
      def all_children?(nodes, index, values)
        child = index + 1
        while child < nodes[index][:subtree_end]
          return false unless values[child]

          child = nodes[child][:subtree_end]
        end
        true
      end

      #: (Array[Runtime::flat_node_t] nodes, usize index, Array[bool] values) -> bool
      def any_child?(nodes, index, values)
        child = index + 1
        while child < nodes[index][:subtree_end]
          return true if values[child]

          child = nodes[child][:subtree_end]
        end
        false
      end

      #: (Array[Runtime::flat_node_t] nodes, usize index) -> bool
      def sets_groups?(nodes, index)
        i = index
        while i < nodes[index][:subtree_end]
          node = nodes[i]
          return true if node[:type] == C::NODE_TYPE_CALL || (node[:type] == C::NODE_TYPE_CAPTURE && node[:capture_num].positive?)

          i += 1
        end
        false
      end

      #: (Array[Runtime::flat_node_t] nodes) -> bool
      def calls?(nodes) = nodes.any? { it[:type] == C::NODE_TYPE_CALL }

      #: (Array[Runtime::flat_node_t] nodes) -> bool
      def reads_levels?(nodes)
        nodes.any? do |node|
          (node[:type] == C::NODE_TYPE_BACK_REF || node[:type] == C::NODE_TYPE_CONDITIONAL) && # rubocop:disable Style/MultipleComparison
            node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_DEPTH)
        end
      end

      # The groups to call when nested in a subroutine. A call adds a
      # frame, so it would change the depth seen by a level reference.
      #
      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups, Array[bool]? inlined, Array[bool] called) -> void
      def mark_nested_calls(nodes, groups, inlined, called)
        return if reads_levels?(nodes)

        nodes.each_with_index do |node, i|
          next if node[:type] != C::NODE_TYPE_CALL || (inlined && inlined[i])

          num = node[:capture_num]
          next if num.zero?

          root = groups[num]
          called[num] = nodes[root][:subtree_end] - root > MAX_NESTED_GROUP_NODES
        end
      end

      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups, usize index) -> bool
      def keep_reachable?(nodes, groups, index)
        called = Array.new(groups.size, false)
        pending = [index] #: Array[usize]
        until pending.empty?
          root = pending.pop
          i = root
          while i < nodes[root][:subtree_end]
            node = nodes[i]
            return true if node[:type] == C::NODE_TYPE_KEEP

            if node[:type] == C::NODE_TYPE_CALL && !called[node[:capture_num]]
              called[node[:capture_num]] = true
              pending << groups[node[:capture_num]]
            end
            i += 1
          end
        end
        false
      end

      # The number of the nearest group around each node; 0, of the whole
      # pattern, for a node in no group.
      #
      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups) -> Array[usize]
      def groups_around(nodes, groups)
        around = Array.new(nodes.size, 0) #: Array[usize]
        open = [0] #: Array[usize]
        nodes.each_with_index do |node, i|
          open.pop while open.size > 1 && i >= nodes[groups[open.last]][:subtree_end]
          around[i] = open.last
          open << node[:capture_num] if node[:type] == C::NODE_TYPE_CAPTURE
        end
        around
      end

      # Whether the matching of each node may reach a `\K`, following the
      # calls; nil in a pattern without one.
      #
      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups) -> Array[bool]?
      def keeps_reachable(nodes, groups)
        return nil unless nodes.any? { it[:type] == C::NODE_TYPE_KEEP }

        around = groups_around(nodes, groups)
        # The groups that reach a group, as they have it or a call to it.
        reaching = [] #: Array[Array[usize]]
        groups.size.times { reaching << [] }
        reached = Array.new(groups.size, false)
        pending = [] #: Array[usize]
        nodes.each_with_index do |node, i|
          if node[:type] == C::NODE_TYPE_KEEP && !reached[around[i]]
            reached[around[i]] = true
            pending << around[i]
          end
          reaching[node[:capture_num]] << around[i] if node[:type] == C::NODE_TYPE_CALL || node[:type] == C::NODE_TYPE_CAPTURE # rubocop:disable Style/MultipleComparison
        end
        until pending.empty?
          reaching[pending.pop].each do |group|
            next if reached[group]

            reached[group] = true
            pending << group
          end
        end
        reachable = Array.new(nodes.size, false)
        nodes.size.times do |k|
          i = nodes.size - 1 - k
          node = nodes[i]
          reachable[i] = node[:type] == C::NODE_TYPE_KEEP || (node[:type] == C::NODE_TYPE_CALL && reached[node[:capture_num]])
          child = i + 1
          while child < node[:subtree_end] && !reachable[i]
            reachable[i] = reachable[child]
            child = nodes[child][:subtree_end]
          end
        end
        reachable
      end
    end
  end
end
