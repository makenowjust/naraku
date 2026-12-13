# frozen_string_literal: true

module Naraku
  class Compiler
    module FlatNodes # :nodoc:
      module_function

      # The index of the group of each number; `nodes.size` for a number of no capture.
      #
      #: (Array[Internal::flat_node_t] nodes) -> Array[usize]
      def groups_of(nodes)
        num_groups = 1 #: usize
        nodes.each { num_groups = it[:capture_num] + 1 if it[:type] == C::NODE_TYPE_CAPTURE && it[:capture_num] >= num_groups }
        groups = Array.new(num_groups, nodes.size)
        groups[0] = 0
        nodes.each_with_index { |node, i| groups[node[:capture_num]] = i if node[:type] == C::NODE_TYPE_CAPTURE }
        groups
      end

      #: (Internal::flat_node_t node) -> u32?
      def upper_bound(node) = node[:flags].anybits?(Internal::FLAT_NODE_FLAG_HAS_UPPER_BOUND) ? node[:upper_bound] : nil

      #: (Array[Internal::flat_node_t] nodes, usize index) -> bool
      def sets_groups?(nodes, index)
        i = index
        while i < nodes[index][:subtree_end]
          node = nodes[i]
          return true if node[:type] == C::NODE_TYPE_CALL || (node[:type] == C::NODE_TYPE_CAPTURE && node[:capture_num].positive?)

          i += 1
        end
        false
      end

      #: (Array[Internal::flat_node_t] nodes) -> bool
      def calls?(nodes) = nodes.any? { it[:type] == C::NODE_TYPE_CALL }

      #: (Array[Internal::flat_node_t] nodes) -> bool
      def reads_levels?(nodes)
        nodes.any? do |node|
          (node[:type] == C::NODE_TYPE_BACK_REF || node[:type] == C::NODE_TYPE_CONDITIONAL) && # rubocop:disable Style/MultipleComparison
            node[:flags].anybits?(Internal::FLAT_NODE_FLAG_HAS_DEPTH)
        end
      end

      #: (Array[Internal::flat_node_t] nodes, Array[usize] groups, usize index) -> bool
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
    end
  end
end
