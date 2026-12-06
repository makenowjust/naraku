# frozen_string_literal: true

module Naraku
  class Compiler
    # The rewrites of the tree (`Tree`) that the builder (`Builder`) makes
    # with the optimizations: the nodes that read one character as sets, the
    # lookaheads of a byte, and the repetitions of repetitions. It is
    # translated to C (kikyo/README.md).
    class TreeRewrites # :nodoc:
      # @rbs!
      #   # A repetition that the builder builds for another: its node, whose
      #   # contents, upper bound and kind it has, and its lower bound.
      #   %a{fields: node min}
      #   type repetition = [usize, u32]

      # The length of a table of the bytes (`INK_PEEK_SIZE`): an entry for each
      # byte, and one for the end of the string.
      INK_PEEK_SIZE = 257 #: usize

      NEWLINE = 0x0A #: u32

      # @rbs @tree: Tree
      # @rbs @enc: C::Encoding
      # @rbs @char_sets: CharSets
      # @rbs @nullable: Nullable

      #: (Tree tree, C::Encoding enc, CharSets char_sets, Nullable nullable) -> void
      def initialize(tree, enc, char_sets, nullable)
        @tree = tree
        @enc = enc
        @char_sets = char_sets
        @nullable = nullable
      end

      # A lookahead of one character of a set of ASCII without NUL, in an
      # encoding compatible with ASCII, is a look at the byte at the position
      # (PEEK): a byte out of ASCII begins a character out of the set, or an
      # invalid one, read as NUL. The table of the bytes of the lookaround at
      # `look`, or `nil`.
      #
      #: (usize look) -> String?
      def byte_peek(look)
        node = @tree.nodes[look]
        positive = node.assertion_type == C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD
        return nil unless positive || node.assertion_type == C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
        # A lookahead with contents, in an encoding compatible with ASCII.
        return nil unless node.subtree_end > look + 1 && ascii_compatible?

        ranges = one_char_set(look + 1)
        return nil if ranges.nil? || ranges.any? { |first, last| first.zero? || last > 0x7F }

        table = Array.new(INK_PEEK_SIZE, positive ? 0 : 1) #: Array[u8]
        ranges.each { |first, last| (last - first + 1).times { table[first + it] = positive ? 1 : 0 } }
        table.pack('C*')
      end

      # Whether the encoding is compatible with ASCII.
      #
      #: () -> bool
      def ascii_compatible? = C.scheme_info(C.encoding_t(@enc)[:scheme])[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE)

      # The set of the characters that the node at `index` reads, if it reads
      # one character of a set as it is (not a sequence, nor a string of a
      # class), or `nil`.
      #
      #: (usize index) -> Array[code_range]?
      def one_char_set(index)
        nodes = @tree.nodes
        i = index
        while nodes[i].type == C::NODE_TYPE_GROUP
          # A group without contents.
          return nil if nodes[i].subtree_end == i + 1

          i += 1
        end
        node = nodes[i]
        case node.type
        when C::NODE_TYPE_LITERAL
          return nil if node.ignore_case

          char = C.scheme_next(C.encoding_t(@enc)[:scheme], node.buf)
          char[:status] == C::CHAR_VALID && char[:len] == node.buf.bytesize ? [[char[:code], char[:code]]] : nil
        when C::NODE_TYPE_DOT
          node.allows_newline ? [[0, CodeRanges::MAX_CODE]] : [[0, NEWLINE - 1], [NEWLINE + 1, CodeRanges::MAX_CODE]]
        when C::NODE_TYPE_CHAR_TYPE then @char_sets.of_node(@tree, i)
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
          return nil if node.class_sets || node.ignore_case || !@char_sets.strings(@tree, i).empty?

          @char_sets.of_node(@tree, i)
        end
      end

      # The repetitions (`+`, `*` or `?`) of `x+` of the same kind (greedy or
      # reluctant), where `x` cannot match the empty string, sets no group and
      # has no `\K`: `(?:x+)+` is `x+`, and `(?:x+)*` and `(?:x+)?` are `x*`.
      # Both ways to read another `x` (in the inner repetition, or in another
      # iteration of the outer one) reach the same positions in the same
      # order, with the same groups: the matching after the second way fails
      # where it failed after the first one. The repetition that the builder
      # builds for the repetition at `index`: itself and its lower bound, or
      # the inner one and the lower bound of the outer one.
      #
      #: (usize index) -> repetition
      def reduce_nested(index)
        nodes = @tree.nodes
        outer = index
        min = nodes[outer].lower_bound
        loop do
          # The outer repetition is `+`, `*` or `?`, and not possessive.
          max = nodes[outer].upper_bound
          break if nodes[outer].quantifier_type == C::QUANTIFIER_TYPE_POSSESSIVE || !(max.nil? ? min <= 1 : min.zero? && max == 1)

          # The inner one is `x+`, of the same kind.
          inner = outer + 1
          inner += 1 while nodes[inner].type == C::NODE_TYPE_GROUP && nodes[inner].subtree_end > inner + 1
          node = nodes[inner]
          break if node.type != C::NODE_TYPE_QUANTIFIER || node.quantifier_type != nodes[outer].quantifier_type ||
                   node.lower_bound != 1 || !node.upper_bound.nil?

          x = inner + 1
          break if @nullable.nullable?(x) || @tree.sets_groups?(x) || @tree.keep_reachable?(x)

          min = max.nil? && min == 1 ? 1 : 0
          outer = inner
        end
        [outer, min]
      end
    end
  end
end
