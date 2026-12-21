# frozen_string_literal: true

module Naraku
  class Compiler
    # The calls that the builder expands in place: those that do not recurse,
    # in a pattern without a level, which reads the groups at a depth of calls.
    # The expansion keeps the captures after it and the flags and switches of the group.
    # @nodoc
    class InlinedCalls
      MAX_ADDED_NODES = 16_384 #: usize

      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @groups: Array[usize]

      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups) -> void
      def initialize(nodes, groups)
        @nodes = nodes
        @groups = groups
      end

      # @kikyo c_ext
      #: () -> Array[bool]
      def find
        nodes = @nodes
        inlined = Array.new(nodes.size, false)
        return inlined if !FlatNodes.calls?(nodes) || FlatNodes.reads_levels?(nodes)

        recursive = recursive_calls
        nodes.each_with_index { |node, i| inlined[i] = true if node[:type] == C::NODE_TYPE_CALL && !recursive[i] }
        return inlined unless inlined.include?(true)

        sizes = Array.new(nodes.size, 0) #: Array[usize]
        added = expanded_size(0, inlined, sizes) - nodes[0][:subtree_end]
        counted = Array.new(@groups.size, false)
        nodes.each_with_index do |node, i|
          return Array.new(nodes.size, false) if added > MAX_ADDED_NODES
          next if node[:type] != C::NODE_TYPE_CALL || inlined[i] || counted[node[:capture_num]]

          counted[node[:capture_num]] = true
          group = @groups[node[:capture_num]]
          added += expanded_size(group, inlined, sizes) - (nodes[group][:subtree_end] - group)
        end
        added > MAX_ADDED_NODES ? Array.new(nodes.size, false) : inlined
      end

      private

      # A group reaches the groups in it and those that the calls in it call,
      # and a call recurses if the group that it calls reaches the nearest
      # group around the call.
      #
      #: () -> Array[bool]
      def recursive_calls
        nodes = @nodes
        around = FlatNodes.groups_around(nodes, @groups)
        outgoing = [] #: Array[Array[usize]]
        incoming = [] #: Array[Array[usize]]
        @groups.size.times do
          outgoing << []
          incoming << []
        end
        nodes.each_with_index do |node, i|
          next if node[:type] != C::NODE_TYPE_CALL && node[:type] != C::NODE_TYPE_CAPTURE

          outgoing[around[i]] << node[:capture_num]
          incoming[node[:capture_num]] << around[i]
        end
        component = components(outgoing, incoming)
        recursive = Array.new(nodes.size, false)
        nodes.each_with_index do |node, i|
          recursive[i] = true if node[:type] == C::NODE_TYPE_CALL && component[around[i]] == component[node[:capture_num]]
        end
        recursive
      end

      # Kosaraju's algorithm.
      #
      #: (Array[Array[usize]] outgoing, Array[Array[usize]] incoming) -> Array[usize]
      def components(outgoing, incoming)
        num_groups = outgoing.size
        order = [] #: Array[usize]
        visited = Array.new(num_groups, false)
        next_edges = Array.new(num_groups, 0) #: Array[usize]
        stack = [] #: Array[usize]
        num_groups.times do |root|
          next if visited[root]

          visited[root] = true
          stack << root
          until stack.empty?
            group = stack.last
            k = next_edges[group]
            if k == outgoing[group].size
              order << group
              stack.pop
              next
            end
            next_edges[group] = k + 1
            target = outgoing[group][k]
            next if visited[target]

            visited[target] = true
            stack << target
          end
        end
        component = Array.new(num_groups, num_groups)
        order.size.times do |j|
          root = order[order.size - 1 - j]
          next if component[root] != num_groups

          component[root] = root
          stack << root
          until stack.empty?
            group = stack.pop
            incoming[group].each do |source|
              next if component[source] != num_groups

              component[source] = root
              stack << source
            end
          end
        end
        component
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
