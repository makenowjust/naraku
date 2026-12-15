# frozen_string_literal: true

module Naraku
  class Compiler
    # The calls that the builder expands in place: those that do not recurse,
    # in a pattern without a level, which reads the groups at a depth of calls.
    # The expansion keeps the captures after it and the options of the group.
    class InlinedCalls # :nodoc:
      MAX_ADDED_NODES = 16_384 #: usize

      # @rbs @nodes: Array[Internal::flat_node_t]
      # @rbs @groups: Array[usize]

      #: (Array[Internal::flat_node_t] nodes, Array[usize] groups) -> void
      def initialize(nodes, groups)
        @nodes = nodes
        @groups = groups
      end

      # @kikyo cext
      #: () -> Array[bool]
      def find
        nodes = @nodes
        inlined = Array.new(nodes.size, false)
        return inlined if FlatNodes.reads_levels?(@nodes)

        recursive = recursive_calls
        nodes.each_with_index { |node, i| inlined[i] = true if node[:type] == C::NODE_TYPE_CALL && !recursive[i] }
        return inlined unless inlined.include?(true)

        sizes = Array.new(nodes.size, 0) #: Array[usize]
        added = expanded_size(0, inlined, sizes) - nodes[0][:subtree_end]
        counted = Array.new(@groups.size, false)
        nodes.each_with_index do |node, i|
          next if node[:type] != C::NODE_TYPE_CALL || inlined[i] || counted[node[:capture_num]]

          counted[node[:capture_num]] = true
          group = @groups[node[:capture_num]]
          added += expanded_size(group, inlined, sizes) - (nodes[group][:subtree_end] - group)
        end
        added > MAX_ADDED_NODES ? Array.new(nodes.size, false) : inlined
      end

      private

      #: () -> Array[bool]
      def recursive_calls
        nodes = @nodes
        recursive = Array.new(nodes.size, false)
        searched = Array.new(@groups.size, false)
        reached = Array.new(nodes.size, false)
        nodes.each do |node|
          next if node[:type] != C::NODE_TYPE_CALL || searched[node[:capture_num]]

          searched[node[:capture_num]] = true
          mark_reached(node[:capture_num], reached)
          nodes.each_with_index do |other, i|
            recursive[i] = true if other[:type] == C::NODE_TYPE_CALL && other[:capture_num] == node[:capture_num] && reached[i]
            reached[i] = false
          end
        end
        recursive
      end

      # `reached` is all false before.
      #
      #: (u32 num, Array[bool] reached) -> void
      def mark_reached(num, reached)
        nodes = @nodes
        pending = [num] #: Array[u32]
        until pending.empty?
          group = @groups[pending.pop]
          i = group
          while i < nodes[group][:subtree_end]
            # A node reached before is so with all its descendants.
            if reached[i]
              i = nodes[i][:subtree_end]
              next
            end
            reached[i] = true
            pending << nodes[i][:capture_num] if nodes[i][:type] == C::NODE_TYPE_CALL
            i += 1
          end
        end
      end

      # Capped just above what adds `MAX_ADDED_NODES`; `sizes` is 0 for the
      # nodes not known yet.
      #
      #: (usize index, Array[bool] inlined, Array[usize] sizes) -> usize
      def expanded_size(index, inlined, sizes)
        nodes = @nodes
        limit = nodes.size + MAX_ADDED_NODES + 1
        stack = [index] #: Array[usize]
        until stack.empty?
          i = stack.last
          if sizes[i] != 0
            stack.pop
            next
          end
          if inlined[i]
            group = @groups[nodes[i][:capture_num]]
            if sizes[group].zero?
              stack << group
              next
            end
            sizes[i] = sizes[group]
            stack.pop
            next
          end
          size = 1 #: usize
          unknown = false
          child = i + 1
          while child < nodes[i][:subtree_end]
            if sizes[child].zero?
              stack << child
              unknown = true
            else
              size = [size + sizes[child], limit].min
            end
            child = nodes[child][:subtree_end]
          end
          next if unknown

          sizes[i] = size
          stack.pop
        end
        sizes[index]
      end
    end
  end
end
