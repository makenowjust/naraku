# frozen_string_literal: true

module Naraku
  class Compiler
    # The rewrites of the tree that the builder (`Builder`) makes with the
    # optimizations: the nodes that read one character as sets, the
    # lookaheads of a byte, and the repetitions of repetitions.
    module TreeRewrites
      # The length of a table of the bytes (`INK_PEEK_SIZE`): an entry for each
      # byte, and one for the end of the string.
      INK_PEEK_SIZE = 257

      private

      # A lookahead of one character of a set of ASCII without NUL, in an
      # encoding compatible with ASCII, is a look at the byte at the position
      # (PEEK): a byte out of ASCII begins a character out of the set, or an
      # invalid one, read as NUL. The table of the bytes, or `nil`.
      def byte_peek(child, dir, positive)
        return nil unless @optimize && dir == :forward && @enc.ascii_compatible?

        ranges = one_char_set(child)
        return nil unless ranges&.all? { |first, last| first >= 1 && last <= 0x7F }

        table = Array.new(INK_PEEK_SIZE, positive ? 0 : 1)
        ranges.each { |first, last| (first..last).each { table[it] = positive ? 1 : 0 } }
        table.pack('C*')
      end

      # The set of the characters that a node reads, if it reads one
      # character of a set as it is (not a sequence, nor a string of a class),
      # or `nil`.
      def one_char_set(node)
        node = node[:child] while node && node[:type] == :group
        case node&.dig(:type)
        when :literal
          return nil if node[:is_ignore_case]

          status, len, code = @enc.next_char(node[:buf])
          status == :valid && len == node[:buf].bytesize ? [[code, code]] : nil
        when :dot then node[:allows_newline] ? [[0, MAX_CODE]] : [[0, NEWLINE - 1], [NEWLINE + 1, MAX_CODE]]
        when :char_type then @char_sets.of_node(@tree, index_of(node))
        when :char_prop, :char_class
          return nil if node[:class_sets] || node[:is_ignore_case] || !@char_sets.strings(@tree, index_of(node)).empty?

          @char_sets.of_node(@tree, index_of(node))
        end
      end

      # The repetitions (`+`, `*` or `?`) of `x+` of the same kind (greedy or
      # reluctant), where `x` cannot match the empty string, sets no group and
      # has no `\K`: `(?:x+)+` is `x+`, and `(?:x+)*` and `(?:x+)?` are `x*`.
      # Both ways to read another `x` (in the inner repetition, or in another
      # iteration of the outer one) reach the same positions in the same
      # order, with the same groups: the matching after the second way fails
      # where it failed after the first one.
      def reduce_nested(node)
        loop do
          outer = [node[:min], node[:max]]
          return node unless node[:quantifier_type] != :possessive && [[1, nil], [0, nil], [0, 1]].include?(outer)

          inner = node[:child]
          inner = inner[:child] while inner[:type] == :group
          return node unless inner[:type] == :quantifier && inner[:quantifier_type] == node[:quantifier_type] &&
                             inner[:min] == 1 && inner[:max].nil?

          x = inner[:child]
          return node if nullable?(x) || sets_groups?(x) || keep_reachable?(x, {}.compare_by_identity)

          node = inner.merge(min: outer == [1, nil] ? 1 : 0)
        end
      end
    end
  end
end
