# frozen_string_literal: true

module Naraku
  class Compiler
    # Whether a node may match the empty string, taking every way the
    # matching may go (an assertion, `\K` and `(?~X)` may; a back reference
    # and a call may if the group may).
    class Nullable # :nodoc:
      # `captures`: the groups of the tree by their numbers.
      def initialize(root, captures)
        @root = root
        @captures = captures
        @groups = nullable_groups
      end

      def nullable?(node) = node_nullable?(node, @groups)

      # Whether the group `num` (0 for the whole pattern) may match the empty
      # string.
      def group?(num) = @groups.key?(num)

      private

      def body(num) = num.zero? ? @root : @captures.fetch(num)

      # The numbers of the groups that may match the empty string: the least
      # fixed point, from none.
      def nullable_groups
        nullable = {}
        loop do
          changed = false
          [0, *@captures.keys].each do |num|
            next if nullable[num] || !node_nullable?(body(num), nullable)

            nullable[num] = true
            changed = true
          end
          return nullable unless changed
        end
      end

      # Whether `node` may match the empty string, the groups of `groups`
      # being the ones that may.
      def node_nullable?(node, groups)
        return true if node.nil?

        case node[:type]
        when :literal then node[:buf].empty?
        when :char_type, :char_prop, :char_class, :string_prop, :char_name, :dot, :newline, :grapheme_cluster then false
        when :keep, :assertion, :absence then true
        when :back_ref then node[:resolved_capture_nums].any? { groups[it] }
        when :call then groups.key?(node[:resolved_capture_num])
        when :quantifier then node[:min].zero? || node_nullable?(node[:child], groups)
        when :capture, :group, :atomic then node_nullable?(node[:child], groups)
        when :conditional then node_nullable?(node[:yes_child], groups) || node_nullable?(node[:no_child], groups)
        when :concat then node[:children].all? { node_nullable?(it, groups) }
        when :alt then node[:children].any? { node_nullable?(it, groups) }
        else raise NotImplementedError, "node #{node[:type]}"
        end
      end
    end
  end
end
