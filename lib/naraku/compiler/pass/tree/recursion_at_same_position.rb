# frozen_string_literal: true

module Naraku
  class Compiler
    # @rbs!
    #   # A direction of reading.
    #   type direction = :forward | :backward

    # Finds a recursion at the same position: the matching may enter a group
    # (or the whole pattern) again, at the same position and in the same
    # direction, by following calls. The matching would never end. Such a
    # pattern is an error, at a call of the recursion.
    #
    # It is judged on the tree, not on a string, taking every way the
    # matching may go:
    #
    # - each branch of an alternation and of a conditional may be taken, and
    #   every assertion may hold;
    # - the contents of a quantifier are read unless its upper bound is 0;
    # - an element may read nothing if it can match the empty string: an
    #   assertion, `\K`, `(?~X)`, a quantifier of the lower bound 0, a back
    #   reference to a group that may read nothing, a call of such a group;
    # - the contents of a lookahead are read forward, and those of a
    #   lookbehind backward, from the current position; the contents of
    #   `(?~X)` are read in the direction of the absence, from the current
    #   position or after it;
    # - reading backward, the elements of a sequence are read from the last;
    # - after a lookaround, the position is back where it was.
    #
    # A way of calls back to a group and a direction (the ones the matching
    # may enter) comes back to the same position if it may read nothing. It
    # may also if it may read both forward and backward, as how many
    # characters it reads is not estimated. Reading in one direction only,
    # the recursion goes on only while characters are read, and ends.
    #
    # The groups and the directions are told by their keys (`key_of`). It is
    # translated to C (kikyo/README.md).
    class RecursionAtSamePosition # :nodoc:
      # The reading on a way of the matching: whether it may read nothing
      # (`none`), whether it may read forward (`forward`) and backward
      # (`backward`), each by some way.
      Reading = Data.define(
        :none, #: bool
        :forward, #: bool
        :backward #: bool
      )

      # A call (the index of its node) that the matching may reach in a group
      # and a direction (`from`, a key), reading in the direction `dir`
      # there, and the reading on the way.
      Edge = Data.define(
        :from, #: usize
        :call, #: usize
        :dir, #: direction
        :reading #: Reading
      )

      # @rbs!
      #   # A node to read, in a direction, after a reading.
      #   %a{fields: index dir reading}
      #   type visit = [usize, direction, Reading]
      #
      #   # A key whose edges are searched, and the next of them.
      #   %a{fields: key next}
      #   type cursor = [usize, usize]

      # @rbs @tree: Tree
      # @rbs @nullable: Nullable
      # @rbs @may_read: Array[bool]

      #: (Tree tree, Nullable nullable) -> void
      def initialize(tree, nullable)
        @tree = tree
        @nullable = nullable
        @may_read = may_read_nodes
      end

      # The first call (in the pattern, whose order the nodes are in) of a
      # recursion at the same position: the index of its node, or `nil`.
      #
      #: () -> usize?
      def find
        edges = entered_edges
        return nil if edges.empty?

        num_keys = @tree.groups.size * 2
        found = Array.new(@tree.nodes.size, false)
        # The calls of the ways back to a group that may read nothing.
        empty = [] #: Array[bool]
        edges.each { empty << it.reading.none } # rubocop:disable Style/MapIntoArray
        empty_components = components(edges, empty)
        edges.each do |edge|
          target = target_of(edge)
          found[edge.call] = true if edge.reading.none && empty_components[edge.from] == empty_components[target]
        end
        # The calls of the groups of ways back (a strongly connected
        # component) that may read both forward and backward.
        all = components(edges, Array.new(edges.size, true))
        forward = Array.new(num_keys, false)
        backward = Array.new(num_keys, false)
        edges.each do |edge|
          component = all[edge.from]
          next if component != all[target_of(edge)]

          forward[component] = true if edge.reading.forward
          backward[component] = true if edge.reading.backward
        end
        # After all the readings of the components are known.
        edges.each do |edge| # rubocop:disable Style/CombinableLoops
          component = all[edge.from]
          next if component != all[target_of(edge)]

          found[edge.call] = true if forward[component] && backward[component]
        end
        found.each_with_index { |call, i| return i if call }
        nil
      end

      private

      # The key of the group `num` entered in the direction `dir`.
      #
      #: (u32 num, direction dir) -> usize
      def key_of(num, dir) = dir == :forward ? num * 2 : (num * 2) + 1

      # The key of the group that the call of `edge` enters, in the direction
      # it is read in.
      #
      #: (Edge edge) -> usize
      def target_of(edge) = key_of(@tree.nodes[edge.call].capture_num, edge.dir)

      # Whether each node may read a character (a call and a back reference
      # are taken to may): from the last node, so that the children of a node
      # come before it.
      #
      #: () -> Array[bool]
      def may_read_nodes
        nodes = @tree.nodes
        may_read = Array.new(nodes.size, false)
        nodes.size.times do |k|
          i = nodes.size - 1 - k
          node = nodes[i]
          children = any_child?(may_read, i)
          may_read[i] =
            case node.type
            when C::NODE_TYPE_LITERAL then !node.buf.empty?
            when C::NODE_TYPE_KEEP, C::NODE_TYPE_ASSERTION then false
            when C::NODE_TYPE_QUANTIFIER then repeats?(node) && children
            when C::NODE_TYPE_CAPTURE, C::NODE_TYPE_GROUP, C::NODE_TYPE_ATOMIC, C::NODE_TYPE_CONDITIONAL, C::NODE_TYPE_CONCAT, C::NODE_TYPE_ALT then children
            else true
            end
        end
        may_read
      end

      # Whether a quantifier reads its child: its upper bound is not 0.
      #
      #: (Tree::Node node) -> bool
      def repeats?(node)
        upper = node.upper_bound
        upper.nil? || upper.positive?
      end

      # Whether a child of the node at `index` is true in `values`.
      #
      #: (Array[bool] values, usize index) -> bool
      def any_child?(values, index)
        child = index + 1
        while child < @tree.nodes[index].subtree_end
          return true if values[child]

          child = @tree.nodes[child].subtree_end
        end
        false
      end

      # The reading after an element read in the direction `dir`, which may
      # read a character if `may_read`, and may read nothing if `nullable`.
      #
      #: (Reading reading, direction dir, bool may_read, bool nullable) -> Reading
      def then_read(reading, dir, may_read, nullable)
        Reading.new(reading.none && nullable, reading.forward || (may_read && dir == :forward),
                    reading.backward || (may_read && dir == :backward))
      end

      # The calls that the matching may reach, from the groups and the
      # directions that it may enter by a call (with the whole pattern read
      # forward), each in the order in which they are entered.
      #
      #: () -> Array[Edge]
      def entered_edges
        entered = Array.new(@tree.groups.size * 2, false)
        start = key_of(0, :forward)
        entered[start] = true
        keys = [start] #: Array[usize]
        edges = [] #: Array[Edge]
        pending = [] #: Array[visit]
        k = 0 #: usize
        while k < keys.size
          first = edges.size
          add_calls(edges, pending, keys[k])
          while first < edges.size
            target = target_of(edges[first])
            unless entered[target]
              entered[target] = true
              keys << target
            end
            first += 1
          end
          k += 1
        end
        edges
      end

      # Adds the calls that the matching of the group and the direction of
      # the key `from` may reach to `edges`: each with the direction it is
      # read in and the reading on the way there, in the order of the
      # matching. `pending` is the stack of the nodes to read, empty before
      # and after (one for all the keys, so that the search from each key
      # allocates nothing but its edges).
      #
      #: (Array[Edge] edges, Array[visit] pending, usize from) -> void
      def add_calls(edges, pending, from)
        nodes = @tree.nodes
        start = Reading.new(true, false, false)
        pending << [@tree.groups[from / 2], from.even? ? :forward : :backward, start]
        until pending.empty?
          index, dir, reading = pending.pop
          node = nodes[index]
          case node.type
          when C::NODE_TYPE_CALL then edges << Edge.new(from, index, dir, reading)
          when C::NODE_TYPE_ASSERTION
            case node.assertion_type
            when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD then push_children(pending, index, :forward, reading)
            when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND, C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND then push_children(pending, index, :backward, reading)
            end
          when C::NODE_TYPE_QUANTIFIER
            next unless repeats?(node)

            # The earlier iterations, if any.
            upper = node.upper_bound
            more = upper.nil? || upper > 1
            push_children(pending, index, dir, then_read(reading, dir, more && any_child?(@may_read, index), true))
          when C::NODE_TYPE_ABSENCE
            # X is read from the current position, or after it.
            push_children(pending, index, dir, then_read(reading, dir, true, true))
          when C::NODE_TYPE_CONCAT
            # Each child after the readings of those before it in the
            # direction: the first read on the top, and the readings from
            # there.
            first = pending.size
            add_children(pending, index, dir, reading)
            reverse_from(pending, first) if dir == :forward
            j = pending.size
            while j > first
              j -= 1
              child, = pending[j]
              pending[j] = [child, dir, reading]
              reading = then_read(reading, dir, @may_read[child], @nullable.nullable?(child))
            end
          else push_children(pending, index, dir, reading)
          end
        end
      end

      # Adds the children of the node at `index` to `pending`, each to read
      # in the direction `dir` after `reading`, the first read first.
      #
      #: (Array[visit] pending, usize index, direction dir, Reading reading) -> void
      def push_children(pending, index, dir, reading)
        first = pending.size
        add_children(pending, index, dir, reading)
        reverse_from(pending, first)
      end

      # Adds the children of the node at `index` to `pending`, each to read
      # in the direction `dir` after `reading`, the last on the top.
      #
      #: (Array[visit] pending, usize index, direction dir, Reading reading) -> void
      def add_children(pending, index, dir, reading)
        nodes = @tree.nodes
        child = index + 1
        while child < nodes[index].subtree_end
          pending << [child, dir, reading]
          child = nodes[child].subtree_end
        end
      end

      # Reverses the visits of `pending` from the index `first`.
      #
      #: (Array[visit] pending, usize first) -> void
      def reverse_from(pending, first)
        return if pending.size - first < 2

        i = first
        j = pending.size - 1
        while i < j
          visit = pending[i]
          pending[i] = pending[j]
          pending[j] = visit
          i += 1
          j -= 1
        end
      end

      # The strongly connected components of the keys, by the edges that are
      # `used`: the component of each key, the same for two keys that reach
      # each other by them. The keys are searched by the edges from them,
      # then each component is found from the key whose search ended last, by
      # the edges to them.
      #
      #: (Array[Edge] edges, Array[bool] used) -> Array[usize]
      def components(edges, used)
        num_keys = @tree.groups.size * 2
        outgoing = [] #: Array[Array[usize]]
        incoming = [] #: Array[Array[usize]]
        num_keys.times do
          outgoing << []
          incoming << []
        end
        edges.each_with_index do |edge, i|
          next unless used[i]

          outgoing[edge.from] << i
          incoming[target_of(edge)] << i
        end
        # The keys in the order in which their searches end.
        order = [] #: Array[usize]
        visited = Array.new(num_keys, false)
        num_keys.times do |root|
          next if visited[root]

          visited[root] = true
          stack = [[root, 0]] #: Array[cursor]
          until stack.empty?
            key, k = stack.last
            if k == outgoing[key].size
              order << key
              stack.pop
              next
            end
            stack[stack.size - 1] = [key, k + 1]
            target = target_of(edges[outgoing[key][k]])
            next if visited[target]

            visited[target] = true
            stack << [target, 0]
          end
        end
        component = Array.new(num_keys, num_keys)
        order.size.times do |j|
          root = order[order.size - 1 - j]
          next if component[root] != num_keys

          component[root] = root
          pending = [root] #: Array[usize]
          until pending.empty?
            key = pending.pop
            incoming[key].each do |i|
              source = edges[i].from
              next if component[source] != num_keys

              component[source] = root
              pending << source
            end
          end
        end
        component
      end
    end
  end
end
