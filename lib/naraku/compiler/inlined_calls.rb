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
    class InlinedCalls # :nodoc:
      MAX_ADDED_NODES = 1 << 14

      # `captures`: the groups of the tree by their numbers.
      def initialize(root, captures)
        @root = root
        @captures = captures
      end

      # The calls to expand, as the keys of a hash by identity.
      def find
        inlined = {}.compare_by_identity
        return inlined if reads_levels?(@root)

        calls = []
        collect_calls(@root, calls)
        return inlined if calls.empty?

        index = calls.each_with_index.to_h.compare_by_identity
        recursive = recursive_calls(calls, index)
        calls.each { inlined[it] = true unless recursive[index[it]] }
        return inlined if inlined.empty?

        sizes = {}.compare_by_identity
        targets = calls.reject { inlined.key?(it) }.map { target(it) }.uniq(&:object_id)
        added = ([@root] + targets).sum { expanded_size(it, inlined, sizes) - tree_size(it) }
        added > MAX_ADDED_NODES ? {}.compare_by_identity : inlined
      end

      private

      def target(call)
        num = call[:resolved_capture_num]
        num.zero? ? @root : @captures.fetch(num)
      end

      def children(node) = [node[:child], node[:yes_child], node[:no_child], *node[:children]].compact

      def reads_levels?(node)
        return true if %i[back_ref conditional].include?(node[:type]) && node[:has_depth]

        children(node).any? { reads_levels?(it) }
      end

      def collect_calls(node, calls)
        calls << node if node[:type] == :call
        children(node).each { collect_calls(it, calls) }
      end

      # The calls of the subtree of `node`, as the bits of an integer.
      def calls_in(node, index)
        own = node[:type] == :call ? 1 << index[node] : 0
        children(node).reduce(own) { |bits, child| bits | calls_in(child, index) }
      end

      # Whether each call recurses: the matching of the group it calls may
      # reach it, by the calls in the group and in the groups they call (the
      # least fixed point).
      def recursive_calls(calls, index)
        groups = calls.map { target(it) }.uniq(&:object_id)
        lexical = groups.to_h { [it, calls_in(it, index)] }.compare_by_identity
        reach = lexical.dup
        loop do
          changed = false
          groups.each do |group|
            bits = (0...calls.size).select { reach[group][it] == 1 }
                                   .reduce(reach[group]) { |acc, i| acc | reach[target(calls[i])] }
            next if bits == reach[group]

            reach[group] = bits
            changed = true
          end
          break unless changed
        end
        calls.map { reach[target(it)][index[it]] == 1 }
      end

      def tree_size(node) = 1 + children(node).sum { tree_size(it) }

      # The number of the nodes of the tree with the calls of `inlined`
      # replaced by the groups they call, expanded too.
      def expanded_size(node, inlined, sizes)
        sizes[node] ||=
          if inlined.key?(node)
            expanded_size(target(node), inlined, sizes)
          else
            1 + children(node).sum { expanded_size(it, inlined, sizes) }
          end
      end
    end
  end
end
