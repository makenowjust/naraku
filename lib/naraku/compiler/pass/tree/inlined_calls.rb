# frozen_string_literal: true

module Naraku
  class Compiler
    # The calls that the builder expands in place: those that do not recurse
    # (the group they call never reaches them again by calls). The expansion
    # of a call reads the group where the call is, in its direction, as its
    # subroutine would: its captures stay after it, and its options are those
    # where the group is written. So the memo locations in it have the
    # dependencies on the structures around the call, and the automaton
    # reads it as the rest of the pattern.
    #
    # The calls are expanded only where the depth of the calls does not
    # matter: in a pattern without the back references and the conditions
    # with a level, which read the groups at a depth. They are not expanded
    # either if the expansion would add more than `MAX_ADDED_NODES` nodes.
    #
    # It is translated to C (kikyo/README.md).
    class InlinedCalls # :nodoc:
      MAX_ADDED_NODES = 16_384 #: usize

      # @rbs @tree: Tree

      #: (Tree tree) -> void
      def initialize(tree)
        @tree = tree
      end

      # Whether each node (by its index) is a call to expand.
      #
      #: () -> Array[bool]
      def find
        nodes = @tree.nodes
        inlined = Array.new(nodes.size, false)
        return inlined if @tree.reads_levels?

        recursive = recursive_calls
        nodes.each_with_index { |node, i| inlined[i] = true if node.type == C::NODE_TYPE_CALL && !recursive[i] }
        return inlined unless inlined.include?(true)

        # The nodes that the expansion adds to the pattern, and to each group
        # that a call not expanded calls (once each).
        sizes = Array.new(nodes.size, 0) #: Array[usize]
        added = expanded_size(0, inlined, sizes) - nodes[0].subtree_end
        counted = Array.new(@tree.groups.size, false)
        nodes.each_with_index do |node, i|
          next if node.type != C::NODE_TYPE_CALL || inlined[i] || counted[node.capture_num]

          counted[node.capture_num] = true
          group = @tree.groups[node.capture_num]
          added += expanded_size(group, inlined, sizes) - (nodes[group].subtree_end - group)
        end
        added > MAX_ADDED_NODES ? Array.new(nodes.size, false) : inlined
      end

      private

      # Whether each call (by the index of its node) recurses: the matching
      # of the group that it calls may reach it, by the calls in the group
      # and in the groups that they call.
      #
      #: () -> Array[bool]
      def recursive_calls
        nodes = @tree.nodes
        recursive = Array.new(nodes.size, false)
        searched = Array.new(@tree.groups.size, false)
        # The nodes reached from a group, cleared after each.
        reached = Array.new(nodes.size, false)
        nodes.each do |node|
          next if node.type != C::NODE_TYPE_CALL || searched[node.capture_num]

          searched[node.capture_num] = true
          mark_reached(node.capture_num, reached)
          nodes.each_with_index do |other, i|
            recursive[i] = true if other.type == C::NODE_TYPE_CALL && other.capture_num == node.capture_num && reached[i]
            reached[i] = false
          end
        end
        recursive
      end

      # Marks in `reached` (all false) the nodes that the matching of the
      # group `num` may reach: those of the group, and those of the groups
      # that their calls call.
      #
      #: (u32 num, Array[bool] reached) -> void
      def mark_reached(num, reached)
        nodes = @tree.nodes
        pending = [num] #: Array[u32]
        until pending.empty?
          group = @tree.groups[pending.pop]
          i = group
          while i < nodes[group].subtree_end
            # A node reached before is so with all its descendants.
            if reached[i]
              i = nodes[i].subtree_end
              next
            end
            reached[i] = true
            pending << nodes[i].capture_num if nodes[i].type == C::NODE_TYPE_CALL
            i += 1
          end
        end
      end

      # The number of the nodes of the subtree of the node at `index`, with
      # the calls of `inlined` replaced by the groups that they call,
      # expanded too; or a number larger than any that adds at most
      # `MAX_ADDED_NODES` nodes, if it is larger. `sizes` has those of the
      # nodes known (0 for the others).
      #
      #: (usize index, Array[bool] inlined, Array[usize] sizes) -> usize
      def expanded_size(index, inlined, sizes)
        nodes = @tree.nodes
        limit = nodes.size + MAX_ADDED_NODES + 1
        stack = [index] #: Array[usize]
        until stack.empty?
          i = stack.last
          if sizes[i] != 0
            stack.pop
            next
          end
          if inlined[i]
            group = @tree.groups[nodes[i].capture_num]
            if sizes[group].zero?
              stack << group
              next
            end
            sizes[i] = sizes[group]
            stack.pop
            next
          end
          # The children, or the size from theirs.
          size = 1 #: usize
          unknown = false
          child = i + 1
          while child < nodes[i].subtree_end
            if sizes[child].zero?
              stack << child
              unknown = true
            else
              size = [size + sizes[child], limit].min
            end
            child = nodes[child].subtree_end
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
