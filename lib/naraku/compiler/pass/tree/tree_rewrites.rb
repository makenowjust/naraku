# frozen_string_literal: true

module Naraku
  class Compiler
    # The rewrites of the tree that the builder makes with the optimizations.
    class TreeRewrites # :nodoc:
      # @rbs!
      #   # `node` gives its contents, upper bound and kind.
      #   # @kikyo fields: node min
      #   type repetition = [usize, u32]

      # An entry for each byte, and one for the end of the string.
      INK_PEEK_SIZE = 257 #: usize

      NEWLINE = 0x0A #: u32

      UNROLL_LIMIT = 16 #: usize

      UNCOUNTED = 0 #: u8
      OPTIONALS = 1 #: u8
      COUNTED = 2 #: u8

      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @groups: Array[usize]
      # @rbs @enc: C::Encoding
      # @rbs @char_sets: CharSets
      # @rbs @nullable: Nullable
      # @rbs @reduced: Array[usize]
      # @rbs @reduced_mins: Array[u32]
      # @rbs @expanded_sizes: Array[usize]
      # @rbs @vacant: Array[bool]

      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups, C::Encoding enc, CharSets char_sets, Nullable nullable,
      #   Array[bool] inlined) -> void
      def initialize(nodes, groups, enc, char_sets, nullable, inlined)
        @nodes = nodes
        @groups = groups
        @enc = enc
        @char_sets = char_sets
        @nullable = nullable
        n = nodes.size
        @reduced = Array.new(n, 0)
        @reduced_mins = Array.new(n, 0)
        @expanded_sizes = Array.new(n, 0)
        n.times do |k|
          i = n - 1 - k
          next if @expanded_sizes[i].positive?

          inlined[i] ? expand_call(i, inlined) : expand(i, inlined)
        end
        @vacant = vacant_nodes
      end

      # A lookahead of one ASCII character other than NUL, in an encoding
      # compatible with ASCII, is a look at the byte: a byte out of ASCII begins
      # a character out of the set, or an invalid one, read as NUL.
      #
      #: (usize look) -> String?
      def byte_peek(look)
        node = @nodes[look]
        positive = node[:assertion_type] == C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD
        return nil unless positive || node[:assertion_type] == C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
        return nil unless node[:subtree_end] > look + 1 && ascii_compatible?

        ranges = one_char_set(look + 1)
        return nil if ranges.nil? || ranges.any? { it.first.zero? || it.last > 0x7F }

        table = Array.new(INK_PEEK_SIZE, positive ? 0 : 1) #: Array[u8]
        ranges.each { |range| (range.last - range.first + 1).times { table[range.first + it] = positive ? 1 : 0 } }
        table.pack('C*')
      end

      #: () -> bool
      def ascii_compatible? = C.scheme_info(C.encoding_t(@enc)[:scheme])[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE)

      #: (usize index) -> Array[C::range]?
      def one_char_set(index)
        nodes = @nodes
        i = index
        while nodes[i][:type] == C::NODE_TYPE_GROUP
          return nil if nodes[i][:subtree_end] == i + 1

          i += 1
        end
        node = nodes[i]
        case node[:type]
        when C::NODE_TYPE_LITERAL
          return nil if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)

          char = C.scheme_next(C.encoding_t(@enc)[:scheme], node[:buf])
          char[:status] == C::CHAR_VALID && char[:len] == node[:buf].bytesize ? [char[:code]..char[:code]] : nil
        when C::NODE_TYPE_DOT
          node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE) ? [0..CodeRanges::MAX_CODE] : [0..(NEWLINE - 1), (NEWLINE + 1)..CodeRanges::MAX_CODE]
        when C::NODE_TYPE_CHAR_TYPE then @char_sets.of_node(i)
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
          return nil if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_CLASS_SETS | Runtime::FLAT_NODE_FLAG_IGNORE_CASE) || !@char_sets.strings(i).empty?

          @char_sets.of_node(i)
        end
      end

      # The repetitions (`+`, `*` or `?`) of `x+` of the same kind, where `x`
      # cannot match the empty string, sets no group and has no `\K`:
      # `(?:x+)+` is `x+`, and `(?:x+)*` and `(?:x+)?` are `x*`. Both ways to
      # read another `x` reach the same positions in the same order, with the
      # same groups, so the second way fails where the first one failed.
      #
      #: (usize index) -> repetition
      def reduce_nested(index) = [@reduced[index], @reduced_mins[index]]

      # Whether the matching of a node reads nothing and changes nothing: an
      # empty string, `x{0}`, and the groups, choices and repetitions of such
      # contents.
      #
      #: (usize index) -> bool
      def vacant?(index) = @vacant[index]

      #: (usize child, u32 min) -> bool
      def unrolled?(child, min)
        !@nullable.nullable?(child) && min.positive? && min * @expanded_sizes[child] <= UNROLL_LIMIT
      end

      #: (usize child, u32 min, u32? max) -> u8
      def rest_kind(child, min, max)
        checks_empty = @nullable.nullable?(child)
        return UNCOUNTED if !checks_empty && min.zero? && max.nil?
        return COUNTED unless min.zero? && !max.nil?
        # One optional iteration ends the repetition either way, so its contents
        # may match the empty string.
        return OPTIONALS if max == 1 || (!checks_empty && max * @expanded_sizes[child] <= UNROLL_LIMIT)

        COUNTED
      end

      private

      # From the last node, so that the children of a node come before it.
      #
      #: () -> Array[bool]
      def vacant_nodes
        vacant = Array.new(@nodes.size, false)
        @nodes.size.times do |k|
          i = @nodes.size - 1 - k
          vacant[i] = vacant_node?(vacant, i)
        end
        vacant
      end

      #: (Array[bool] vacant, usize index) -> bool
      def vacant_node?(vacant, index)
        node = @nodes[index]
        case node[:type]
        when C::NODE_TYPE_LITERAL then node[:buf].empty?
        when C::NODE_TYPE_QUANTIFIER
          max = FlatNodes.upper_bound(node)
          (!max.nil? && max.zero?) || all_vacant?(vacant, index)
        when C::NODE_TYPE_GROUP, C::NODE_TYPE_ATOMIC, C::NODE_TYPE_CONCAT, C::NODE_TYPE_ALT then all_vacant?(vacant, index)
        else false
        end
      end

      #: (Array[bool] vacant, usize index) -> bool
      def all_vacant?(vacant, index)
        child = index + 1
        while child < @nodes[index][:subtree_end]
          return false unless vacant[child]

          child = @nodes[child][:subtree_end]
        end
        true
      end

      #: (usize index, Array[bool] inlined) -> void
      def expand_call(index, inlined)
        nodes = @nodes
        stack = [index] #: Array[usize]
        until stack.empty?
          i = stack.last
          if @expanded_sizes[i].positive?
            stack.pop
            next
          end
          pending = false
          if inlined[i]
            group = @groups[nodes[i][:capture_num]]
            if @expanded_sizes[group].zero?
              stack << group
              pending = true
            end
          else
            child = i + 1
            while child < nodes[i][:subtree_end]
              if @expanded_sizes[child].zero?
                stack << child
                pending = true
              end
              child = nodes[child][:subtree_end]
            end
          end
          next if pending

          expand(i, inlined)
          stack.pop
        end
      end

      #: (usize i, Array[bool] inlined) -> void
      def expand(i, inlined)
        node = @nodes[i]
        if inlined[i]
          @expanded_sizes[i] = @expanded_sizes[@groups[node[:capture_num]]]
          return
        end
        if node[:type] == C::NODE_TYPE_QUANTIFIER
          reduce(i)
          outer = @reduced[i]
          child = outer + 1
          copies = num_copies(child, @reduced_mins[i], FlatNodes.upper_bound(@nodes[outer]))
          @expanded_sizes[i] = child - i + (copies * @expanded_sizes[child])
          return
        end

        size = 1 #: usize
        child = i + 1
        while child < node[:subtree_end]
          size += @expanded_sizes[child]
          child = @nodes[child][:subtree_end]
        end
        @expanded_sizes[i] = size
      end

      #: (usize index) -> void
      def reduce(index)
        nodes = @nodes
        outer = nodes[index]
        min = outer[:lower_bound]
        max = FlatNodes.upper_bound(outer)
        @reduced[index] = index
        @reduced_mins[index] = min
        return if outer[:quantifier_type] == C::QUANTIFIER_TYPE_POSSESSIVE || !(max.nil? ? min <= 1 : min.zero? && max == 1)

        inner = index + 1
        inner += 1 while nodes[inner][:type] == C::NODE_TYPE_GROUP && nodes[inner][:subtree_end] > inner + 1
        node = nodes[inner]
        return if node[:type] != C::NODE_TYPE_QUANTIFIER || node[:quantifier_type] != outer[:quantifier_type] ||
                  node[:lower_bound] != 1 || !FlatNodes.upper_bound(node).nil?

        x = inner + 1
        return if @nullable.nullable?(x) || FlatNodes.sets_groups?(@nodes, x) || FlatNodes.keep_reachable?(@nodes, @groups, x)

        @reduced[index] = @reduced[inner]
        @reduced_mins[index] = max.nil? && min == 1 ? 1 : 0
      end

      #: (usize child, u32 min, u32? max) -> u32
      def num_copies(child, min, max)
        return min + num_rest_copies(child, 0, max.nil? ? nil : max - min) if unrolled?(child, min)

        num_rest_copies(child, min, max)
      end

      #: (usize child, u32 min, u32? max) -> u32
      def num_rest_copies(child, min, max)
        return 1 if max.nil? || rest_kind(child, min, max) != OPTIONALS

        max
      end
    end
  end
end
