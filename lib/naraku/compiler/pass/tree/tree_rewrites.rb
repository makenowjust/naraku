# frozen_string_literal: true

module Naraku
  class Compiler
    # The rewrites of the tree that the builder makes with the optimizations.
    # @nodoc
    class TreeRewrites
      # @rbs!
      #   # `node` gives its contents, upper bound and kind.
      #   # @kikyo fields: node min
      #   type repetition = [usize, u32]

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
      # @rbs @dropped: Array[bool]

      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups, C::Encoding enc, CharSets char_sets, Nullable nullable,
      #   Array[bool]? inlined) -> void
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
        @vacant = Array.new(n, false)
        n.times do |k|
          i = n - 1 - k
          @vacant[i] = vacant_node?(i)
          next if @expanded_sizes[i].positive?

          if inlined && inlined[i]
            expand_call(i, inlined)
          else
            expand(i)
          end
        end
        @dropped = Array.new(inlined.nil? ? 0 : n, false)
        @dropped.size.times { drop_merged_repetitions(it) if nodes[it][:type] == C::NODE_TYPE_CONCAT }
      end

      # Adjacent branches that read one character each are one set: they set no
      # group, so the later ones fail where the first one failed.
      #
      #: (Array[usize] children, bool optimize) -> Array[TreeReads::way]
      def alt_ways(children, optimize)
        ways = [] #: Array[TreeReads::way]
        k = 0 #: usize
        while k < children.size
          set = optimize ? one_char_set(children[k]) : nil #: Array[C::code_range]?
          run_end = k + 1
          union = [] #: Array[C::code_range]
          unless set.nil?
            set.each { union << it }
            while run_end < children.size
              next_set = one_char_set(children[run_end])
              break if next_set.nil?

              next_set.each { union << it }
              run_end += 1
            end
          end
          ways << (run_end == k + 1 ? TreeReads::Build.new(children[k]) : TreeReads::ReadSet.new(CodeRanges.normalize(union)))
          k = run_end
        end
        ways
      end

      # Whether the node is a repetition `x*` next to another one of the same
      # `x` without an upper bound and of the same kind, which together match
      # as the other one alone: `.*.*` is `.*`.
      #
      #: (usize index) -> bool
      def dropped?(index) = @dropped[index]

      # A lookahead of one ASCII character other than NUL, in an encoding
      # compatible with ASCII, is a look at the byte: a byte out of ASCII begins
      # a character out of the set, or an invalid one, read as NUL.
      #
      #: (usize look) -> String?
      def byte_peek(look)
        node = @nodes[look]
        positive = node[:assertion_type] == C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD
        return nil unless positive || node[:assertion_type] == C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
        return nil unless node[:subtree_end] > look + 1 && FirstBytes.ascii_compatible?(@enc)

        ranges = one_char_set(look + 1)
        return nil if ranges.nil? || ranges.any? { it.first.zero? || it.last > 0x7F }

        table = Array.new(Runtime::PEEK_SIZE, positive ? 0 : 1) #: Array[u8]
        ranges.each { |range| (range.last - range.first + 1).times { table[range.first + it] = positive ? 1 : 0 } }
        table.pack('C*')
      end

      #: (usize index) -> Array[C::code_range]?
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

      #: (usize index) -> bool
      def vacant_node?(index)
        node = @nodes[index]
        case node[:type]
        when C::NODE_TYPE_LITERAL then node[:buf].empty?
        when C::NODE_TYPE_QUANTIFIER
          max = FlatNodes.upper_bound(node)
          (!max.nil? && max.zero?) || all_vacant?(index)
        when C::NODE_TYPE_GROUP, C::NODE_TYPE_ATOMIC, C::NODE_TYPE_CONCAT, C::NODE_TYPE_ALT then all_vacant?(index)
        else false
        end
      end

      #: (usize index) -> bool
      def all_vacant?(index)
        child = index + 1
        while child < @nodes[index][:subtree_end]
          return false unless @vacant[child]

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
          if inlined[i]
            group = @groups[nodes[i][:capture_num]]
            if @expanded_sizes[group].zero?
              stack << group
            else
              @expanded_sizes[i] = @expanded_sizes[group]
              stack.pop
            end
            next
          end

          pending = false
          child = i + 1
          while child < nodes[i][:subtree_end]
            if @expanded_sizes[child].zero?
              stack << child
              pending = true
            end
            child = nodes[child][:subtree_end]
          end
          next if pending

          expand(i)
          stack.pop
        end
      end

      #: (usize i) -> void
      def expand(i)
        node = @nodes[i]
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

      #: (usize concat) -> void
      def drop_merged_repetitions(concat)
        nodes = @nodes
        none = nodes.size
        last = none
        child = concat + 1
        while child < nodes[concat][:subtree_end]
          first = edge_repetition(child, false)
          drop_one_of(last, first) if last != none && first != none
          last = edge_repetition(child, true)
          child = nodes[child][:subtree_end]
        end
      end

      # The repetition that the node reads first, or last, through the groups
      # and the concatenations; `@nodes.size` if none.
      #
      #: (usize index, bool last) -> usize
      def edge_repetition(index, last)
        nodes = @nodes
        i = index
        while nodes[i][:subtree_end] > i + 1 && (nodes[i][:type] == C::NODE_TYPE_GROUP || nodes[i][:type] == C::NODE_TYPE_CONCAT) # rubocop:disable Style/MultipleComparison
          stop = last && nodes[i][:type] == C::NODE_TYPE_CONCAT ? nodes[i][:subtree_end] : 0
          child = i + 1
          child = nodes[child][:subtree_end] while nodes[child][:subtree_end] < stop
          i = child
        end
        nodes[i][:type] == C::NODE_TYPE_QUANTIFIER ? i : nodes.size
      end

      #: (usize a, usize b) -> void
      def drop_one_of(a, b)
        nodes = @nodes
        kind = nodes[a][:quantifier_type]
        return if kind == C::QUANTIFIER_TYPE_POSSESSIVE || nodes[b][:quantifier_type] != kind
        return unless FlatNodes.upper_bound(nodes[a]).nil? && FlatNodes.upper_bound(nodes[b]).nil?
        return unless @reduced[a] == a && @reduced[b] == b && same_char?(a + 1, b + 1)

        if nodes[b][:lower_bound].zero?
          @dropped[b] = true
        elsif nodes[a][:lower_bound].zero?
          @dropped[a] = true
        end
      end

      #: (usize a, usize b) -> bool
      def same_char?(a, b)
        return false if @nodes[leaf_of(a)][:type] != @nodes[leaf_of(b)][:type]

        set_a = one_char_set(a)
        set_b = one_char_set(b)
        return false if set_a.nil? || set_b.nil?

        return false if set_a.size != set_b.size

        set_a.size.times { |k| return false if set_a[k].first != set_b[k].first || set_a[k].last != set_b[k].last }
        true
      end

      #: (usize index) -> usize
      def leaf_of(index)
        i = index
        i += 1 while @nodes[i][:type] == C::NODE_TYPE_GROUP && @nodes[i][:subtree_end] > i + 1
        i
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
