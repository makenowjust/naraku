# frozen_string_literal: true

module Naraku
  class Compiler
    # What each node can read and which branches it can take before the fast
    # compiler lays out its instructions. Calls are analyzed to a fixed point.
    # @nodoc
    class TreeFacts
      # @rbs!
      #   # @kikyo fields: node code read
      #   type unit_way = [usize, u32, usize]

      # What a node reads first and lets pass to what follows it.
      Summary = Struct.new(
        :own, #: FirstBytes::byte_set
        :pass, #: FirstBytes::byte_set
        :sure, #: bool
        :term, #: u8
        :ops #: u8
      )

      # The terminators of a node in a forward region: none, the first in a
      # forward region, or the first in a lookbehind.
      PURE = 0 #: u8
      TERMINATED = 1 #: u8
      BACKWARD = 2 #: u8

      attr_reader :bits #: FirstByteSets
      attr_reader :reads #: TreeReads
      attr_reader :rewrites #: TreeRewrites
      attr_reader :char_sets #: CharSets
      attr_reader :nullable #: Nullable
      attr_reader :units #: bool
      attr_reader :first_unit #: FirstBytes::byte_set

      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @groups: Array[usize]
      # @rbs @enc: C::Encoding
      # @rbs @exprs: Array[Runtime::flat_class_expr_t]
      # @rbs @folds: CaseFolds
      # @rbs @facts_bits: FirstByteSets
      # @rbs @own: Array[FirstBytes::byte_set]
      # @rbs @pass: Array[FirstBytes::byte_set]
      # @rbs @sure: Array[bool]
      # @rbs @terms: Array[u8]
      # @rbs @ops: Array[u8]
      # @rbs @changed: bool
      # @rbs @ranges: Array[Array[C::code_range]]
      # @rbs @sequences: Array[Array[Array[u32]]]
      # @rbs @strings: Array[String]
      # @rbs @literal_parts: Array[Array[Array[u32]]]
      # @rbs @peeks: Array[String?]
      # Alternatives keep the same order in either direction. Only sequence nodes need both caches.
      # @rbs @forward_ways: Array[Array[TreeReads::way]]
      # @rbs @backward_ways: Array[Array[TreeReads::way]]
      # @rbs @children: Array[usize]
      # @rbs @calls_before: Array[usize]
      # @rbs @call_roots: Array[usize]
      # @rbs @recursive: bool
      # @rbs @analyzed: Array[bool]
      # @rbs @called: Array[bool]

      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Array[usize] groups, C::Encoding enc,
      #   C::EncodingCache encoding_cache) -> void
      def initialize(nodes, exprs, groups, enc, encoding_cache)
        @nodes = nodes
        @exprs = exprs
        @groups = groups
        @enc = enc
        names = Names.new(enc)
        @folds = CaseFolds.new(enc, encoding_cache)
        @char_sets = CharSets.new(nodes, exprs, enc, encoding_cache, names, @folds)
        @nullable = Nullable.new(nodes, groups)
        @rewrites = TreeRewrites.new(nodes, groups, enc, @char_sets, @nullable, nil)
        @reads = TreeReads.new(nodes, exprs, enc, names, @folds)
        @bits = FirstByteSets.new(enc, @folds, false)
        @facts_bits = @bits
        @units = FirstBytes.units?(enc)
        n = nodes.size
        @own = Array.new(n, 0)
        @pass = Array.new(n, 0)
        @sure = Array.new(n, false)
        @terms = Array.new(n, PURE)
        @ops = Array.new(n, 0)
        @changed = false
        @ranges = Array.new(n, [])
        empty_sequences = [] #: Array[Array[u32]]
        @sequences = Array.new(n, empty_sequences)
        @strings = Array.new(n, '')
        @literal_parts = Array.new(n, empty_sequences)
        @peeks = Array.new(n, nil)
        empty_ways = [] #: Array[TreeReads::way]
        @forward_ways = Array.new(n, empty_ways)
        @backward_ways = Array.new(n, empty_ways)
        @children = []
        @calls_before = []
        @call_roots = []
        @recursive = false
        @analyzed = []
        @called = []

        collect_class_sets
        order_calls
        # Reuse the work arrays for the analysis by units and by bytes.
        @first_unit = 0
        if @units
          @facts_bits = FirstByteSets.new(@enc, @folds, true)
          solve
          @first_unit = @own[0] | @pass[0]
          clear_facts
          @facts_bits = @bits
        end
        solve
      end

      #: (usize i) -> FirstBytes::byte_set
      def own(i) = @own[i]

      #: (usize i, FirstBytes::byte_set after) -> FirstBytes::byte_set
      def first(i, after) = @own[i] | (after & @pass[i])

      #: (usize i) -> bool
      def sure?(i) = @sure[i]

      #: (usize i) -> bool
      def single_op?(i) = @ops[i] == 1

      #: (usize i) -> u8
      def term(i) = @terms[i]

      #: (usize group) -> bool
      def called?(group) = @called[group]

      #: (usize i) -> Array[C::code_range]
      def ranges(i) = @ranges[i]

      #: (usize i) -> bool
      def sequences?(i) = !@sequences[i].empty?

      #: (usize i) -> String
      def string(i) = @strings[i]

      #: (usize i) -> Array[Array[u32]]
      def literal_parts(i) = @literal_parts[i]

      #: (usize i) -> String?
      def peek(i) = @peeks[i]

      #: (usize i) -> bool
      def child?(i) = @nodes[i][:subtree_end] > i + 1

      # Reuses the same buffer on every call.
      #
      #: (usize i) -> Array[usize]
      def collect_children(i)
        @children.pop until @children.empty?
        child = i + 1
        while child < @nodes[i][:subtree_end]
          @children << child
          child = @nodes[child][:subtree_end]
        end
        @children
      end

      #: (usize i) -> Array[TreeReads::way]
      def alt_ways(i)
        return @forward_ways[i] unless @forward_ways[i].empty?

        collect_children(i)
        ways = @rewrites.alt_ways(@children, true)
        @forward_ways[i] = ways
        ways
      end

      #: (usize i, bool forward) -> Array[TreeReads::way]
      def sequence_ways(i, forward)
        ways = forward ? @forward_ways[i] : @backward_ways[i]
        return ways unless ways.empty?

        ways = @reads.sequence_ways(i, @ranges[i], @sequences[i], !class_sets?(i), forward)
        if forward
          @forward_ways[i] = ways
        else
          @backward_ways[i] = ways
        end
        ways
      end

      private

      # Again while a call reaches a group that reaches it, at most once more
      # for each group on a way of calls.
      #
      #: () -> void
      def solve
        if @call_roots.empty?
          analyze_subtree(0)
          return
        end

        loop do
          @changed = false
          @call_roots.each { analyze_subtree(it) }
          break unless @recursive && @changed
        end
        analyze_subtree(0)
      end

      #: (usize root) -> void
      def analyze_subtree(root)
        i = @nodes[root][:subtree_end]
        while i > root
          i -= 1
          next if !@analyzed.empty? && @analyzed[i] && @calls_before[@nodes[i][:subtree_end]] == @calls_before[i]

          store(i, facts_of(i))
          @analyzed[i] = true unless @analyzed.empty?
        end
      end

      # The groups that the calls read, each after those that its calls read
      # unless they reach it again.
      #
      #: () -> void
      def order_calls
        return unless FlatNodes.calls?(@nodes)

        nodes = @nodes
        calls = 0 #: usize
        @calls_before << 0
        nodes.each do |node|
          calls += 1 if node[:type] == C::NODE_TYPE_CALL
          @calls_before << calls
          @analyzed << false
        end
        levels = FlatNodes.reads_levels?(@nodes)
        @groups.size.times { @called << false }
        nodes.each { |node| @called[node[:capture_num]] = true if node[:type] == C::NODE_TYPE_CALL && !levels }
        open = Array.new(@groups.size, false)
        done = Array.new(@groups.size, false)
        stack = [] #: Array[u32]
        positions = [] #: Array[usize]
        nodes.each do |node|
          next if node[:type] != C::NODE_TYPE_CALL || open[node[:capture_num]] || done[node[:capture_num]]

          open[node[:capture_num]] = true
          stack << node[:capture_num]
          positions << @groups[node[:capture_num]]
          until stack.empty?
            root = @groups[stack.last]
            i = positions.last
            i += 1 while i < nodes[root][:subtree_end] && nodes[i][:type] != C::NODE_TYPE_CALL
            if i == nodes[root][:subtree_end]
              num = stack.pop
              positions.pop
              open[num] = false
              done[num] = true
              @call_roots << root
              next
            end

            positions[positions.size - 1] = i + 1
            callee = nodes[i][:capture_num]
            @recursive = true if open[callee]
            next if open[callee] || done[callee]

            open[callee] = true
            stack << callee
            positions << @groups[callee]
          end
        end
      end

      #: (usize i, Summary facts) -> void
      def store(i, facts)
        if @own[i] != facts.own || @pass[i] != facts.pass || @sure[i] != facts.sure || @terms[i] != facts.term ||
           @ops[i] != facts.ops
          @changed = true
        end
        @own[i] = facts.own
        @pass[i] = facts.pass
        @sure[i] = facts.sure
        @terms[i] = facts.term
        @ops[i] = facts.ops
      end

      #: () -> void
      def clear_facts
        @nodes.size.times do |i|
          @own[i] = 0
          @pass[i] = 0
          @sure[i] = false
          @terms[i] = PURE
          @ops[i] = 0
        end
        @analyzed.size.times { @analyzed[it] = false }
      end

      #: (usize i) -> Summary
      def facts_of(i)
        node = @nodes[i]
        case node[:type]
        when C::NODE_TYPE_LITERAL then literal_facts(i, node[:buf])
        when C::NODE_TYPE_CHAR_NAME
          @strings[i] = @reads.char_name_bytes(i)
          literal_facts(i, @strings[i])
        when C::NODE_TYPE_CHAR_TYPE
          @ranges[i] = @char_sets.of_node(i)
          facts_of_set(@ranges[i])
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS then class_facts(i)
        when C::NODE_TYPE_DOT
          return read_facts(FirstBytes::ALL_BYTES) if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE)

          read_facts(@facts_bits.any_but_newline)
        when C::NODE_TYPE_GRAPHEME_CLUSTER then read_facts(FirstBytes::ALL_BYTES)
        when C::NODE_TYPE_NEWLINE then newline_facts
        when C::NODE_TYPE_ASSERTION then assertion_facts(i)
        when C::NODE_TYPE_QUANTIFIER then quantifier_facts(i)
        when C::NODE_TYPE_CAPTURE
          node[:capture_num].positive? ? with_ops(child_facts(i), 2) : child_facts(i)
        when C::NODE_TYPE_GROUP then child_facts(i)
        when C::NODE_TYPE_ATOMIC then atomic(child_facts(i))
        when C::NODE_TYPE_BACK_REF then read_facts(FirstBytes::ANYTHING)
        when C::NODE_TYPE_CALL then call_facts(@groups[node[:capture_num]])
        when C::NODE_TYPE_KEEP then Summary.new(0, FirstBytes::ANYTHING, true, PURE, 1)
        when C::NODE_TYPE_CONCAT then concat_facts(i)
        else ways_facts(alt_ways(i))
        end
      end

      #: () -> Summary
      def empty_facts = Summary.new(0, FirstBytes::ANYTHING, true, PURE, 0)

      #: (FirstBytes::byte_set own) -> Summary
      def read_facts(own) = Summary.new(own, 0, false, PURE, 1)

      #: (Summary facts, u8 ops) -> Summary
      def with_ops(facts, ops)
        Summary.new(facts.own, facts.pass, facts.sure, facts.term, add_ops(facts.ops, ops))
      end

      #: (Array[C::code_range] ranges) -> Summary
      def facts_of_set(ranges) = read_facts(@facts_bits.set(ranges))

      #: (usize i) -> Summary
      def copy_facts(i) = Summary.new(@own[i], @pass[i], @sure[i], @terms[i], @ops[i])

      #: (usize i) -> Summary
      def child_facts(i) = child?(i) ? copy_facts(i + 1) : empty_facts

      # As if the group returned to anything.
      #
      #: (usize root) -> Summary
      def call_facts(root) = Summary.new(@own[root] | @pass[root], 0, false, TERMINATED, 2)

      #: (u8 a, u8 b) -> u8
      def add_ops(a, b) = [a + b, 2].min

      # The node `i` followed by what `facts` are of.
      #
      #: (Summary facts, usize i) -> Summary
      def prepend(facts, i)
        Summary.new(@own[i] | (facts.own & @pass[i]), facts.pass & @pass[i], facts.sure && @sure[i], @terms[i] == PURE ? facts.term : @terms[i],
                    add_ops(facts.ops, @ops[i]))
      end

      #: (Summary facts) -> Summary
      def atomic(facts)
        Summary.new(facts.own | facts.pass, 0, facts.sure, facts.term,
                    add_ops(facts.ops, 2))
      end

      #: () -> Summary
      def newline_facts
        crlf = @reads.crlf
        newlines = @reads.newlines
        Summary.new(@facts_bits.str(crlf) | @facts_bits.set(newlines), 0, false, TERMINATED, 2)
      end

      #: (usize i, String buf) -> Summary
      def literal_facts(i, buf)
        return read_facts(@facts_bits.str(buf)) unless @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)

        folded_literal_facts(i, buf)
      end

      #: (usize i, String buf) -> Summary
      def folded_literal_facts(i, buf)
        parts = @reads.literal_parts(i, buf)
        @literal_parts[i] = parts
        return empty_facts if parts.empty?

        first = parts.first
        ops = parts.size > 1 ? 2 : 1 #: u8
        if @reads.folded_from_others?(first.first, i)
          node = @nodes[i]
          return Summary.new(@facts_bits.fold_str(first, node[:charset_mode], node[:case_fold]), 0, false, PURE, ops)
        end

        bytes = @reads.encode_all(first)
        Summary.new(@facts_bits.str(bytes), 0, false, PURE, ops)
      end

      # In the order of the nodes, as `Builder` reports the errors.
      #
      #: () -> void
      def collect_class_sets
        @nodes.each_with_index do |node, i|
          type = node[:type]
          next unless class_sets?(i) && (type == C::NODE_TYPE_CHAR_CLASS || type == C::NODE_TYPE_CHAR_PROP) # rubocop:disable Style/MultipleComparison

          set = ClassSet.of_node(@nodes, @exprs, i, Names.new(@enc), @char_sets, @folds)
          @ranges[i] = set.singles
          @sequences[i] = set.sequences
        end
      end

      #: (usize i) -> bool
      def class_sets?(i) = @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_CLASS_SETS)

      #: (usize i) -> Summary
      def class_facts(i)
        unless class_sets?(i)
          if @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
            ranges, sequences = @char_sets.ignore_case(i)
            @ranges[i] = ranges
            @sequences[i] = sequences
          else
            @ranges[i] = @char_sets.of_node(i)
            @sequences[i] = @char_sets.strings(i)
          end
        end
        return facts_of_set(@ranges[i]) if @sequences[i].empty?

        ways_facts(sequence_ways(i, true))
      end

      #: (Array[TreeReads::way] ways) -> Summary
      def ways_facts(ways)
        return facts_of_set([]) if ways.empty?
        return task_facts(ways[0]) if ways.size == 1

        own = 0 #: FirstBytes::byte_set
        pass = 0 #: FirstBytes::byte_set
        ways.each do |way|
          facts = task_facts(way)
          own |= facts.own
          pass |= facts.pass
        end
        Summary.new(own, pass, false, TERMINATED, 2)
      end

      #: (TreeReads::way task) -> Summary
      def task_facts(task)
        case task
        when TreeReads::Build then copy_facts(task.node)
        when TreeReads::ReadSet then facts_of_set(task.ranges)
        when TreeReads::ReadFolded then with_ops(facts_of_set(task.ranges), 1)
        when TreeReads::ReadTrie
          Summary.new(trie_first(task.trie, task.bytes), 0, false, trie_term(task.trie), 2)
        else empty_facts
        end
      end

      #: (usize trie, String bytes) -> FirstBytes::byte_set
      def trie_first(trie, bytes)
        size = @facts_bits.unit_size
        return @facts_bits.str(bytes) if bytes.bytesize >= size

        first = 0 #: FirstBytes::byte_set
        stack = [] #: Array[unit_way]
        stack << [trie, @facts_bits.read_unit(0, 0, bytes), bytes.bytesize]
        until stack.empty?
          way = stack.pop
          node, code, read = way
          @reads.trie_ways(node, true).each do |child, tail|
            longer = @facts_bits.read_unit(code, read, tail)
            if read + tail.bytesize >= size
              first |= @facts_bits.unit_bits(longer)
            else
              stack << [child, longer, read + tail.bytesize]
            end
          end
        end
        first
      end

      #: (usize trie) -> u8
      def trie_term(trie)
        node = trie
        term = PURE #: u8
        loop do
          ways = @reads.trie_ways(node, true)
          terminal = @reads.trie_terminal?(node)
          count = ways.size
          count += 1 if terminal
          term = TERMINATED if count > 1
          break if term == TERMINATED || terminal || ways.empty?

          node = ways[0][0]
        end
        term
      end

      #: (usize i) -> Summary
      def assertion_facts(i)
        node = @nodes[i]
        case node[:assertion_type]
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
          peek = @rewrites.byte_peek(i)
          @peeks[i] = peek
          return Summary.new(0, FirstByteSets.table_bits(peek), false, PURE, 1) unless peek.nil?
          return Summary.new(0, FirstBytes::ANYTHING, false, TERMINATED, 2) if node[:assertion_type] == C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD

          facts = child_facts(i)
          Summary.new(0, facts.own | facts.pass, facts.sure, facts.term,
                      add_ops(facts.ops, 2))
        when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND
          facts = child_facts(i)
          term = facts.term == PURE ? PURE : BACKWARD
          Summary.new(0, FirstBytes::ANYTHING, facts.sure, term, add_ops(facts.ops, 2))
        when C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND
          Summary.new(0, FirstBytes::ANYTHING, false, TERMINATED, 2)
        else Summary.new(0, FirstBytes::ANYTHING, false, PURE, 1)
        end
      end

      #: (usize i) -> Summary
      def quantifier_facts(i)
        return empty_facts if @rewrites.vacant?(i)

        index, min = @rewrites.reduce_nested(i)
        node = @nodes[index]
        max = FlatNodes.upper_bound(node)
        child = index + 1
        unrolled = @rewrites.unrolled?(child, min)
        facts = unrolled && !max.nil? && max == min ? empty_facts : Summary.new(@own[child], FirstBytes::ANYTHING, false, TERMINATED, 2)
        min.times { facts = prepend(facts, child) } if unrolled
        node[:quantifier_type] == C::QUANTIFIER_TYPE_POSSESSIVE ? atomic(facts) : facts
      end

      #: (usize i) -> Summary
      def concat_facts(i)
        facts = empty_facts
        collect_children(i)
        @children.size.times { |k| facts = prepend(facts, @children[@children.size - 1 - k]) }
        facts
      end
    end
  end
end
