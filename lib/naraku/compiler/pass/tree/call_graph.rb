# frozen_string_literal: true

module Naraku
  class Compiler
    # Vertices are capture groups, optionally distinguished by direction.
    # @nodoc
    class CallGraph
      # @rbs @outgoing: Array[Array[usize]]
      # @rbs @incoming: Array[Array[usize]]

      #: (usize size) -> void
      def initialize(size)
        @outgoing = Array.new(size) { [] }
        @incoming = Array.new(size) { [] }
      end

      #: (usize source, usize target) -> void
      def add_edge(source, target)
        @outgoing[source] << target
        @incoming[target] << source
      end

      # Kosaraju's algorithm.
      #
      #: () -> Array[usize]
      def components
        size = @outgoing.size
        order = [] #: Array[usize]
        visited = Array.new(size, false)
        next_edges = Array.new(size, 0) #: Array[usize]
        stack = [] #: Array[usize]
        size.times do |root|
          next if visited[root]

          visited[root] = true
          stack << root
          until stack.empty?
            vertex = stack.last
            k = next_edges[vertex]
            if k == @outgoing[vertex].size
              order << vertex
              stack.pop
              next
            end
            next_edges[vertex] = k + 1
            target = @outgoing[vertex][k]
            next if visited[target]

            visited[target] = true
            stack << target
          end
        end
        component = Array.new(size, size)
        order.size.times do |j|
          root = order[order.size - 1 - j]
          next if component[root] != size

          component[root] = root
          stack << root
          until stack.empty?
            vertex = stack.pop
            @incoming[vertex].each do |source|
              next if component[source] != size

              component[source] = root
              stack << source
            end
          end
        end
        component
      end
    end
  end
end
