# frozen_string_literal: true

module Naraku
  class Compiler
    # Lowers a tree to the instructions of the program of a fast compile, in
    # the words of the engine, without the IR.
    # @nodoc
    class TreeLowering # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   type label_kind = :through | :start | :stub | :call
      #
      #   # @kikyo fields: kind index
      #   type label = [label_kind, usize]
      #
      #   # @kikyo fields: insn operand label
      #   type fixup = [usize, usize, label]
      #
      #   # @kikyo fields: targets from rest
      #   type stub = [Array[usize], usize, Array[FirstBytes::byte_set]]
      #
      #   # @kikyo fields: node code read
      #   type unit_way = [usize, u32, usize]

      Build = Data.define(
        :node #: usize
      )

      ReadSet = Data.define(
        :ranges #: Array[C::code_range]
      )

      ReadStr = Data.define(
        :bytes #: String
      )

      ReadNothing = Data.define

      ReadFolded = Data.define(
        :ranges, #: Array[C::code_range]
        :rest, #: Array[u32]
        :node #: usize
      )

      ReadTrie = Data.define(
        :trie, #: usize
        :bytes, #: String
        :shorter_first #: bool
      )

      EndCapture = Data.define(
        :group #: u32
      )

      EndAtomic = Data.define(
        :atomic #: usize
      )

      EndLook = Data.define(
        :look #: usize
      )

      EndNegLook = Data.define(
        :look #: usize
      )

      Goto = Data.define(
        :point #: usize
      )

      RepeatEnd = Data.define(
        :repeat, #: usize
        :head #: usize
      )

      Optional = Data.define(
        :child, #: usize
        :exit, #: usize
        :greedy, #: bool
        :left #: u32
      )

      RepeatRest = Data.define(
        :node, #: usize
        :min, #: u32
        :max, #: u32?
        :greedy, #: bool
        :unrolled #: bool
      )

      Match = Data.define

      Subroutine = Data.define(
        :node #: usize
      )

      Return = Data.define

      # @rbs!
      #   type task = Build | ReadSet | ReadStr | ReadNothing | ReadFolded | ReadTrie | EndCapture | EndAtomic | EndLook
      #             | EndNegLook | Goto | RepeatEnd | Optional | RepeatRest | Match | Subroutine | Return

      # The arrays of the program that `lower` writes: the instructions; the
      # strings, by their offsets in `bytes`; the first and the last code of
      # each range of the sets, and where the ranges of each set end; and
      # whether each set is of all the codes, which has no ranges.
      Parts = Data.define(
        :insns, #: Array[Runtime::insn_t]
        :strs, #: Array[Runtime::str_t]
        :bytes, #: String
        :ranges, #: Array[u32]
        :set_ends, #: Array[usize]
        :set_shared #: Array[bool]
      )

      # What a node reads first and lets pass to what follows it.
      Facts = Struct.new(
        :own, #: FirstBytes::byte_set
        :pass, #: FirstBytes::byte_set
        :sure, #: bool
        :term, #: u8
        :ops #: u8
      )

      Frame = Struct.new(
        :task, #: task
        :nxt, #: usize
        :first_bytes, #: FirstBytes::byte_set
        :sure, #: bool
        :forward, #: bool
        :back, #: bool
        :term_back #: u8
      )

      Point = Struct.new(
        :frame, #: usize
        :first_bytes, #: FirstBytes::byte_set
        :sure, #: bool
        :place, #: bool
        :placed, #: bool
        :start, #: usize
        :through, #: usize
        :head, #: bool
        :loop #: usize
      )

      # `repeat` is `nil` for a loop that counts nothing, and `char_set` is the
      # set of a loop of a character.
      Loop = Struct.new(
        :body, #: usize
        :exit, #: usize
        :greedy, #: bool
        :repeat, #: u32?
        :char_set, #: u32?
        :backward, #: bool
        :waiting #: bool
      )

      # The terminators of a node in a forward region: none, the first in a
      # forward region, or the first in a lookbehind.
      PURE = 0 #: u8
      TERMINATED = 1 #: u8
      BACKWARD = 2 #: u8

      MATCH_FRAME = 0 #: usize

      attr_reader :ir #: IR
      attr_reader :num_units #: usize
      attr_reader :repeat_exits #: Array[usize]
      attr_reader :num_places #: usize
      attr_reader :prefilter #: Runtime::prefilter_t
      attr_reader :parts #: Parts
      attr_reader :num_strs #: usize
      attr_reader :num_sets #: usize
      # In words, 2 of each range.
      attr_reader :num_ranges #: usize

      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @exprs: Array[Runtime::flat_class_expr_t]
      # @rbs @groups: Array[usize]
      # @rbs @enc: C::Encoding
      # @rbs @folds: CaseFolds
      # @rbs @char_sets: CharSets
      # @rbs @nullable: Nullable
      # @rbs @rewrites: TreeRewrites
      # @rbs @reads: TreeReads
      # @rbs @bits: FirstByteSets
      # @rbs @unit_bits: FirstByteSets
      # @rbs @facts_bits: FirstByteSets
      # @rbs @units: bool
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
      # @rbs @alt_ways: Array[Array[task]]
      # @rbs @forward_ways: Array[Array[task]]
      # @rbs @backward_ways: Array[Array[task]]
      # @rbs @children: Array[usize]
      # @rbs @frames: Array[Frame]
      # @rbs @points: Array[Point]
      # @rbs @loops: Array[Loop]
      # @rbs @pending: Array[usize]
      # @rbs @current: usize
      # @rbs @ops_in_block: usize
      # @rbs @memo_insn: u32?
      # @rbs @last_insn: usize
      # 1 past the last string and set of each key, and 1 past that of the same
      # key before each, or 0.
      # @rbs @str_heads: Hash[u64, usize]
      # @rbs @str_next: Array[usize]
      # @rbs @set_heads: Hash[u64, usize]
      # @rbs @set_next: Array[usize]
      # @rbs @strs: Array[String]
      # @rbs @fixups: Array[fixup]
      # @rbs @stubs: Array[stub]
      # @rbs @stub_starts: Array[usize]
      # @rbs @repeat_exit_points: Array[usize]
      # @rbs @peek_tables: Hash[Lowering::peek_ways, usize]
      # @rbs @all_ways: usize?
      # @rbs @calls_before: Array[usize]
      # @rbs @call_roots: Array[usize]
      # @rbs @recursive: bool
      # @rbs @analyzed: Array[bool]
      # @rbs @called: Array[bool]
      # @rbs @in_subroutine: bool
      # @rbs @subroutines: Array[Builder::subroutine]
      # @rbs @subroutine_indices: Hash[Builder::subroutine, usize]
      # @rbs @subroutine_entries: Array[usize]
      # @rbs @subroutine_calls: Array[usize]

      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Array[usize] groups, C::Encoding enc,
      #   C::EncodingCache encoding_cache, usize pattern_length) -> void
      def initialize(nodes, exprs, groups, enc, encoding_cache, pattern_length)
        @nodes = nodes
        @exprs = exprs
        @groups = groups
        @enc = enc
        names = Names.new(enc)
        @folds = CaseFolds.new(enc, encoding_cache)
        @char_sets = CharSets.new(nodes, exprs, enc, encoding_cache, names, @folds)
        @nullable = Nullable.new(nodes, groups)
        @rewrites = TreeRewrites.new(nodes, groups, enc, @char_sets, @nullable, Array.new(nodes.size, false))
        @reads = TreeReads.new(nodes, exprs, enc, names, @folds)
        @bits = FirstByteSets.new(enc, @folds, false)
        @unit_bits = FirstByteSets.new(enc, @folds, true)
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
        @sequences = Array.new(n, [])
        @strings = Array.new(n, '')
        @literal_parts = Array.new(n, [])
        @peeks = Array.new(n, nil)
        @alt_ways = Array.new(n, [])
        @forward_ways = Array.new(n, [])
        @backward_ways = Array.new(n, [])
        @ir = IR.new(pattern_length)
        @parts = Parts.new([], [], ''.b, [], [], [])
        @last_insn = 0
        @num_strs = 0
        @num_sets = 0
        @num_ranges = 0
        @str_heads = {}
        @str_next = []
        @set_heads = {}
        @set_next = []
        @num_units = 0
        @repeat_exits = []
        @num_places = 0
        @prefilter = Prefilter.none
        @children = []
        # Patterns make about one and a half frames for each node, and the frame of the match.
        @frames = Intrinsics.array_with_capacity(n + (n / 2) + 1)
        @points = Intrinsics.array_with_capacity(n)
        @loops = []
        @pending = []
        @current = 0
        @ops_in_block = 0
        @memo_insn = nil
        @strs = []
        @fixups = Intrinsics.array_with_capacity(n)
        @stubs = []
        @stub_starts = []
        @repeat_exit_points = []
        @peek_tables = {}
        @all_ways = nil
        @calls_before = []
        @call_roots = []
        @recursive = false
        @analyzed = []
        @called = []
        @in_subroutine = false
        @subroutines = []
        @subroutine_indices = {}
        @subroutine_entries = []
        @subroutine_calls = []
      end

      # Whether the pattern is lowered without the IR.
      #
      #: (Array[Runtime::flat_node_t] nodes, Array[usize] groups) -> bool
      def self.lowers?(nodes, groups)
        behind_end = 0 #: usize
        behind = [] #: Array[u32]
        nodes.each_with_index do |node, i|
          case node[:type]
          when C::NODE_TYPE_CONDITIONAL, C::NODE_TYPE_ABSENCE then return false
          when C::NODE_TYPE_CALL then behind << node[:capture_num] if i < behind_end
          when C::NODE_TYPE_ASSERTION
            case node[:assertion_type]
            when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND, C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND
              behind_end = [behind_end, node[:subtree_end]].max
            when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
              return false if i < behind_end
            end
          end
        end

        reached = Array.new(groups.size, false)
        until behind.empty?
          num = behind.pop
          next if reached[num]

          reached[num] = true
          root = groups[num]
          i = root
          while i < nodes[root][:subtree_end]
            node = nodes[i]
            behind << node[:capture_num] if node[:type] == C::NODE_TYPE_CALL
            return false if node[:type] == C::NODE_TYPE_ASSERTION && lookahead?(node[:assertion_type])

            i += 1
          end
        end
        true
      end

      #: (C::assertion_type_t type) -> bool
      def self.lookahead?(type)
        type == C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD || type == C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD # rubocop:disable Style/MultipleComparison
      end

      #: (u32 num_captures) -> void
      def lower(num_captures)
        @ir.num_captures = num_captures
        collect_class_sets
        order_calls
        first_unit = 0 #: FirstBytes::byte_set
        if @units
          @facts_bits = @unit_bits
          analyze
          first_unit = @own[0] | @pass[0]
          clear_facts
          @facts_bits = @bits
        end
        analyze
        @frames << Frame.new(Match.new, MATCH_FRAME, FirstBytes::ANYTHING, true, true, false, PURE)
        @pending << new_point(new_frame(Build.new(0), MATCH_FRAME, true, false), false)
        k = 0 #: usize
        loop do
          lay_out_pending
          break if k == @subroutines.size

          @in_subroutine = true
          begin_subroutine(k)
          k += 1
        end
        @subroutine_calls.each { @num_places += 1 if it >= 2 }
        emit_stubs
        @ir.check_parts(@num_units)
        @fixups.each { |at, operand, target| fix(at, operand, start_of(target)) }
        @repeat_exit_points.each { @repeat_exits << @points[it].start }
        @prefilter = prefilter_of(@own[0] | @pass[0], first_unit)
      end

      # The prefilter of a program of a string alone, or else of the first
      # bytes alone: the first byte if it is one, or else the table of the
      # first bytes, or of the first units.
      #
      #: (FirstBytes::byte_set first, FirstBytes::byte_set first_unit) -> Runtime::prefilter_t
      def prefilter_of(first, first_unit)
        if @num_units == 2 && @ir.num_captures.zero? && Bytecode.code_at(@parts.insns, 0) == Runtime::OP_STR
          str = Bytecode.operand(@parts.insns, 0, 0)
          whole = Prefilter.of_string(@parts.bytes, @parts.strs[str][:offset], @parts.strs[str][:len], str, @enc)
          return whole if whole
        end
        no_bound = Runtime::PREFILTER_NO_BOUND
        bytes = first & FirstBytes::ALL_BYTES
        if !first.anybits?(FirstBytes::END_OF_STRING) && bytes.to_s(2).count('1') == 1
          literal = [] #: Array[u8]
          literal << (bytes.bit_length - 1)
          return {
            kind: Runtime::PREFILTER_LITERAL, str: str(literal.pack('C*')), offset: 0, offset2: 0, min_distance: 0,
            max_distance: 0, flags: 0, head: 0, min_len: 0, max_to_end: no_bound, max_reach: no_bound
          }
        end
        table = Prefilter.head_bits(first)
        flags = Runtime::PREFILTER_HEAD #: Runtime::prefilter_flag_t
        if table.nil? && @units
          table = Prefilter.head_bits(first_unit)
          flags = Runtime::PREFILTER_HEAD_BY_UNITS
        end
        return Prefilter.none if table.nil?

        {
          kind: Runtime::PREFILTER_NONE, str: 0, offset: 0, offset2: 0, min_distance: 0, max_distance: 0,
          flags:, head: str(table), min_len: 0, max_to_end: no_bound, max_reach: no_bound
        }
      end

      private

      # ----------------------------------------------------------------------
      # The facts of the nodes
      # ----------------------------------------------------------------------

      # Again while a call reaches a group that reaches it, at most once more
      # for each group on a way of calls.
      #
      #: () -> void
      def analyze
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

      #: (usize i, Facts facts) -> void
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

      #: (usize i) -> Facts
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
        when C::NODE_TYPE_KEEP then Facts.new(0, FirstBytes::ANYTHING, true, PURE, 1)
        when C::NODE_TYPE_CONCAT then concat_facts(i)
        else ways_facts(alt_ways(i))
        end
      end

      #: () -> Facts
      def empty_facts = Facts.new(0, FirstBytes::ANYTHING, true, PURE, 0)

      #: (FirstBytes::byte_set own) -> Facts
      def read_facts(own) = Facts.new(own, 0, false, PURE, 1)

      #: (Facts facts, u8 ops) -> Facts
      def with_ops(facts, ops)
        Facts.new(facts.own, facts.pass, facts.sure, facts.term, add_ops(facts.ops, ops))
      end

      #: (Array[C::code_range] ranges) -> Facts
      def facts_of_set(ranges) = read_facts(@facts_bits.set(ranges))

      #: (usize i) -> Facts
      def copy_facts(i) = Facts.new(@own[i], @pass[i], @sure[i], @terms[i], @ops[i])

      #: (usize i) -> Facts
      def child_facts(i) = child?(i) ? copy_facts(i + 1) : empty_facts

      # As if the group returned to anything.
      #
      #: (usize root) -> Facts
      def call_facts(root) = Facts.new(@own[root] | @pass[root], 0, false, TERMINATED, 2)

      #: (u8 a, u8 b) -> u8
      def add_ops(a, b) = [a + b, 2].min

      # The node `i` followed by what `facts` are of.
      #
      #: (Facts facts, usize i) -> Facts
      def prepend(facts, i)
        Facts.new(@own[i] | (facts.own & @pass[i]), facts.pass & @pass[i], facts.sure && @sure[i], @terms[i] == PURE ? facts.term : @terms[i],
                  add_ops(facts.ops, @ops[i]))
      end

      #: (Facts facts) -> Facts
      def atomic(facts)
        Facts.new(facts.own | facts.pass, 0, facts.sure, facts.term,
                  add_ops(facts.ops, 2))
      end

      #: () -> Facts
      def newline_facts
        crlf = @reads.crlf
        newlines = @reads.newlines
        Facts.new(@facts_bits.str(crlf) | @facts_bits.set(newlines), 0, false, TERMINATED, 2)
      end

      #: (usize i, String buf) -> Facts
      def literal_facts(i, buf)
        return read_facts(@facts_bits.str(buf)) unless @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)

        folded_literal_facts(i, buf)
      end

      #: (usize i, String buf) -> Facts
      def folded_literal_facts(i, buf)
        parts = @reads.literal_parts(i, buf)
        @literal_parts[i] = parts
        return empty_facts if parts.empty?

        first = parts.first
        ops = parts.size > 1 ? 2 : 1 #: u8
        if @reads.folded_from_others?(first.first, i)
          node = @nodes[i]
          return Facts.new(@facts_bits.fold_str(first, node[:charset_mode], node[:case_fold]), 0, false, PURE, ops)
        end

        bytes = @reads.encode_all(first)
        Facts.new(@facts_bits.str(bytes), 0, false, PURE, ops)
      end

      # In the order of the nodes, as `Build` reports the errors.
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

      #: (usize i) -> Facts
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

      #: (Array[task] ways) -> Facts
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
        Facts.new(own, pass, false, TERMINATED, 2)
      end

      #: (task task) -> Facts
      def task_facts(task)
        case task
        when Build then copy_facts(task.node)
        when ReadSet then facts_of_set(task.ranges)
        when ReadFolded then with_ops(facts_of_set(task.ranges), 1)
        when ReadTrie
          Facts.new(trie_first(task.trie, task.bytes), 0, false, trie_term(task.trie), 2)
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

      #: (usize i) -> Facts
      def assertion_facts(i)
        node = @nodes[i]
        case node[:assertion_type]
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
          peek = @rewrites.byte_peek(i)
          @peeks[i] = peek
          return Facts.new(0, FirstByteSets.table_bits(peek), false, PURE, 1) unless peek.nil?
          return Facts.new(0, FirstBytes::ANYTHING, false, TERMINATED, 2) if node[:assertion_type] == C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD

          facts = child_facts(i)
          Facts.new(0, facts.own | facts.pass, facts.sure, facts.term,
                    add_ops(facts.ops, 2))
        when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND
          facts = child_facts(i)
          term = facts.term == PURE ? PURE : BACKWARD
          Facts.new(0, FirstBytes::ANYTHING, facts.sure, term, add_ops(facts.ops, 2))
        when C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND
          Facts.new(0, FirstBytes::ANYTHING, false, TERMINATED, 2)
        else Facts.new(0, FirstBytes::ANYTHING, false, PURE, 1)
        end
      end

      #: (usize i) -> Facts
      def quantifier_facts(i)
        return empty_facts if @rewrites.vacant?(i)

        index, min = @rewrites.reduce_nested(i)
        node = @nodes[index]
        max = FlatNodes.upper_bound(node)
        child = index + 1
        if @rewrites.unrolled?(child, min)
          facts = rest_facts(child, 0, max.nil? ? nil : max - min, true)
          min.times { facts = prepend(facts, child) }
        else
          facts = rest_facts(child, min, max, false)
        end
        node[:quantifier_type] == C::QUANTIFIER_TYPE_POSSESSIVE ? atomic(facts) : facts
      end

      #: (usize child, u32 min, u32? max, bool unrolled) -> Facts
      def rest_facts(child, min, max, unrolled)
        return empty_facts if unrolled && !max.nil? && max.zero?
        if !max.nil? && max.zero? && @rewrites.rest_kind(child, min, max) == TreeRewrites::OPTIONALS
          return Facts.new(0, FirstBytes::ANYTHING, true, TERMINATED, 0)
        end

        Facts.new(@own[child], FirstBytes::ANYTHING, false, TERMINATED, 2)
      end

      #: (usize i) -> Facts
      def concat_facts(i)
        facts = empty_facts
        collect_children(i)
        @children.size.times { |k| facts = prepend(facts, @children[@children.size - 1 - k]) }
        facts
      end

      # ----------------------------------------------------------------------
      # The shapes of the nodes
      # ----------------------------------------------------------------------

      #: (usize i) -> bool
      def child?(i) = @nodes[i][:subtree_end] > i + 1

      #: (usize i) -> void
      def collect_children(i)
        @children.pop until @children.empty?
        child = i + 1
        while child < @nodes[i][:subtree_end]
          @children << child
          child = @nodes[child][:subtree_end]
        end
      end

      #: (usize i) -> Array[task]
      def alt_ways(i)
        return @alt_ways[i] unless @alt_ways[i].empty?

        collect_children(i)
        ways = [] #: Array[task]
        k = 0 #: usize
        while k < @children.size
          set = @rewrites.one_char_set(@children[k])
          run_end = k + 1
          union = [] #: Array[C::code_range]
          unless set.nil?
            set.each { union << it }
            while run_end < @children.size
              next_set = @rewrites.one_char_set(@children[run_end])
              break if next_set.nil?

              next_set.each { union << it }
              run_end += 1
            end
          end
          ways << (run_end == k + 1 ? Build.new(@children[k]) : ReadSet.new(CodeRanges.normalize(union)))
          k = run_end
        end
        @alt_ways[i] = ways
        ways
      end

      #: (usize i, bool forward) -> Array[task]
      def sequence_ways(i, forward)
        ways = forward ? @forward_ways[i] : @backward_ways[i]
        return ways unless ways.empty?

        ways = new_sequence_ways(i, @ranges[i], @sequences[i], !class_sets?(i), forward)
        if forward
          @forward_ways[i] = ways
        else
          @backward_ways[i] = ways
        end
        ways
      end

      #: (usize i, Array[C::code_range] ranges, Array[Array[u32]] sequences, bool shorter_first, bool forward) -> Array[task]
      def new_sequence_ways(i, ranges, sequences, shorter_first, forward)
        nonempty = [] #: Array[Array[u32]]
        sequences.each { nonempty << it unless it.empty? }
        others = [] #: Array[task]
        if @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          nonempty.each do |folded|
            @reads.folded_firsts(i, folded, forward).each_with_index do |chars, k|
              rest = @reads.folded_rest(folded, k + 1, forward)
              others << ReadFolded.new(CodeRanges.normalize(chars.map { it..it }), rest, i) unless chars.empty?
            end
          end
        else
          trie = @reads.new_trie(nonempty, forward)
          @reads.trie_ways(trie, forward).each { |child, bytes| others << ReadTrie.new(child, bytes, shorter_first) }
        end
        ways = [] #: Array[task]
        others.each { ways << it } unless shorter_first
        ways << ReadSet.new(ranges) unless ranges.empty?
        ways << ReadNothing.new if nonempty.size < sequences.size
        others.each { ways << it } if shorter_first
        ways
      end

      # The set of the loop of a character that `x` makes, or `nil`.
      #
      #: (usize x) -> u32?
      def lone_set(x)
        return nil unless @ops[x] == 1 && @terms[x] == PURE

        nodes = @nodes
        i = x
        loop do
          node = nodes[i]
          case node[:type]
          when C::NODE_TYPE_GROUP then i += 1
          when C::NODE_TYPE_CONCAT
            collect_children(i)
            @children.each { |child| i = child if @ops[child] == 1 }
          when C::NODE_TYPE_QUANTIFIER
            index, = @rewrites.reduce_nested(i)
            return nil unless nodes[index][:quantifier_type] != C::QUANTIFIER_TYPE_POSSESSIVE

            i = index + 1
          when C::NODE_TYPE_ALT
            ways = alt_ways(i)
            way = ways[0]
            case way
            when ReadSet then return set(way.ranges)
            when Build then i = way.node
            else return nil
            end
          when C::NODE_TYPE_LITERAL, C::NODE_TYPE_CHAR_NAME
            bytes = node[:type] == C::NODE_TYPE_LITERAL ? node[:buf] : @strings[i]
            if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
              part = @literal_parts[i][0]
              return nil if @reads.folded_from_others?(part.first, i)

              bytes = @reads.encode_all(part)
            end
            char = C.scheme_next(C.encoding_t(@enc)[:scheme], bytes)
            return nil unless char[:status] == C::CHAR_VALID && char[:len] == bytes.bytesize

            return set([char[:code]..char[:code]])
          when C::NODE_TYPE_CHAR_TYPE then return set(@ranges[i])
          when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
            return @sequences[i].empty? ? set(@ranges[i]) : nil
          when C::NODE_TYPE_DOT
            return set([0..CodeRanges::MAX_CODE]) if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE)

            return set([0..(Lowering::NEWLINE - 1), (Lowering::NEWLINE + 1)..CodeRanges::MAX_CODE])
          else return nil
          end
        end
        nil
      end

      # ----------------------------------------------------------------------
      # Frames and points
      # ----------------------------------------------------------------------

      # A frame is what is left to read after a position, which takes `task`
      # and goes on at `nxt`; a point is the beginning of a block of the IR.
      #
      #: (task task, usize nxt, bool forward, bool back) -> usize
      def new_frame(task, nxt, forward, back)
        after = @frames[nxt].first_bytes
        sure_after = @frames[nxt].sure
        first = 0 #: FirstBytes::byte_set
        sure = false
        case task
        when Build
          node = task.node
          if nested_call?(node)
            first = @own[node] | @pass[node]
          else
            first = @own[node] | (after & @pass[node])
            sure = @sure[node] && sure_after
          end
        when Subroutine then first = @own[task.node] | @pass[task.node]
        when ReadSet, ReadFolded then first = @bits.set(task.ranges)
        when ReadStr, ReadTrie then first = @bits.str(task.bytes)
        when ReadNothing, EndCapture
          first = after
          sure = sure_after
        when EndAtomic, EndLook
          first = FirstBytes::ANYTHING
          sure = sure_after
        when EndNegLook, Return then first = FirstBytes::ANYTHING
        when Goto
          first = @points[task.point].first_bytes
          sure = @points[task.point].sure
        when RepeatEnd then first = @points[task.head].first_bytes
        when Optional then first = optional_first(task.child, task.exit, task.left)
        when RepeatRest
          facts = rest_facts(task.node + 1, task.min, task.max, task.unrolled)
          first = facts.own | (after & facts.pass)
          sure = facts.sure && sure_after
        when Match
          first = FirstBytes::ANYTHING
          sure = true
        end
        @ir.check_index(@frames.size)
        @frames << Frame.new(task, nxt, first, sure, forward, back, PURE)
        @frames.size - 1
      end

      #: (usize child, usize exit, u32 left) -> FirstBytes::byte_set
      def optional_first(child, exit, left)
        value = @points[exit].first_bytes
        left.times { value = @own[child] | (value & @pass[child]) | @points[exit].first_bytes }
        value
      end

      #: (usize frame, bool place) -> usize
      def new_point(frame, place)
        point = @points.size
        @points << Point.new(frame, @frames[frame].first_bytes, @frames[frame].sure, place, false, 0, point, false, 0)
        point
      end

      #: (FirstBytes::byte_set first, bool place, usize loop) -> usize
      def new_head(first, place, loop)
        point = new_point(MATCH_FRAME, place)
        @points[point].first_bytes = first
        @points[point].sure = false
        @points[point].head = true
        @points[point].loop = loop
        point
      end

      #: (usize point) -> void
      def place(point)
        # Check once per block before saving its instruction position.
        @ir.check_parts(@num_units)
        @points[point].placed = true
        @points[point].start = @num_units
        @current = point
        @ops_in_block = 0
        @memo_insn = nil
        return unless @points[point].place

        @num_places += 1
        return if @points[point].head

        @memo_insn = @num_units
        emit(Runtime::OP_MEMO, Runtime::NO_MEMO, 0, 0)
      end

      #: (usize point) -> usize
      def enter(point)
        place(point)
        @points[point].frame
      end

      #: () -> void
      def lay_out_pending
        until @pending.empty?
          point = @pending.pop
          next if @points[point].placed

          current = enter(point) #: u32?
          loop do
            frame = current
            break if frame.nil?

            current = step(frame)
          end
        end
      end

      # The group is after a MEMO that only the calls of a group called more
      # than once go through.
      #
      #: (usize index) -> void
      def begin_subroutine(index)
        num, dir = @subroutines[index]
        forward = dir == :forward
        root = @groups[num]
        returned = new_frame(Return.new, MATCH_FRAME, forward, !forward)
        entry = new_point(new_frame(Subroutine.new(root), returned, forward, !forward), false)
        @subroutine_entries << entry
        emit(Runtime::OP_MEMO, Runtime::NO_MEMO, 0, 0)
        @pending << entry
      end

      #: (usize i) -> usize
      def subtree_size(i) = @nodes[i][:subtree_end] - i

      #: (usize i) -> bool
      def nested_call?(i)
        node = @nodes[i]
        @in_subroutine && node[:type] == C::NODE_TYPE_CAPTURE && node[:capture_num].positive? && @called[node[:capture_num]] &&
          subtree_size(i) > Builder::MAX_NESTED_GROUP_NODES
      end

      #: (u32 num, usize nxt, bool forward) -> usize
      def call_subroutine(num, nxt, forward)
        key = [num, forward ? :forward : :backward] #: Builder::subroutine
        index = @subroutine_indices[key] ||= add_subroutine(key)
        @subroutine_calls[index] += 1
        after = new_point(nxt, !@frames[nxt].sure)
        flush_strs
        emit(Runtime::OP_CALL, 0, 0, 0)
        label_operand(1, [:call, index])
        enter(after)
      end

      #: (Builder::subroutine key) -> usize
      def add_subroutine(key)
        @subroutines << key
        @subroutine_calls << 0
        @subroutines.size - 1
      end

      #: (usize point) -> usize
      def through(point)
        found = point
        found = @points[found].through while @points[found].through != found
        found
      end

      # Whether the block of the position of `frame` ends in a lookbehind.
      #
      #: (usize frame) -> bool
      def terminator_back?(frame)
        path = [] #: Array[usize]
        found = false
        current = frame
        loop do
          known = @frames[current].term_back
          unless known == PURE
            found = known == BACKWARD
            break
          end

          path << current
          task = @frames[current].task
          ends = true
          term = PURE
          case task
          when Build
            term = @terms[task.node]
            ends = term != PURE
          when EndCapture, EndAtomic, EndLook, ReadSet, ReadStr, ReadNothing, ReadFolded then ends = false
          when RepeatRest
            max = task.max
            ends = !(task.unrolled && !max.nil? && max.zero?)
          end
          if ends
            found = @frames[current].back || term == BACKWARD
            break
          end
          current = @frames[current].nxt
        end
        path.each { @frames[it].term_back = found ? BACKWARD : TERMINATED }
        found
      end

      # ----------------------------------------------------------------------
      # Instructions
      # ----------------------------------------------------------------------

      #: (Runtime::opcode_t op, u32 a, u32 b, u32 c) -> void
      def emit(op, a, b, c)
        units = Runtime.insn_units(op)
        units.times { @parts.insns << { words: [0, 0] } }
        Bytecode.put_insn(@parts.insns, @num_units, op, a, b, c)
        @last_insn = @num_units
        @num_units += units
      end

      #: (Runtime::opcode_t op, u32 a, u32 b, u32 c) -> void
      def emit_op(op, a, b, c)
        flush_strs
        emit(op, a, b, c)
        @ops_in_block += 1
      end

      #: () -> void
      def flush_strs
        return if @strs.empty?

        index = add_str(@strs)
        @strs.clear
        emit(Runtime::OP_STR, index, 0, 0)
      end

      # ----------------------------------------------------------------------
      # Strings and sets
      # ----------------------------------------------------------------------

      #: (String bytes) -> usize
      def str(bytes) = add_str([bytes])

      # The string of the bytes of `pieces` one after another, or the string
      # before that has them.
      #
      #: (Array[String] pieces) -> usize
      def add_str(pieces)
        len = 0 #: usize
        hash = 0 #: u64
        pieces.each do |piece|
          i = 0 #: usize
          while i < piece.bytesize
            hash = ((hash * 31) + piece.getbyte(i)) & 0xFFFF_FFFF
            i += 1
          end
          len += piece.bytesize
        end
        key = len & 0xFFFF_FFFF #: u64
        key <<= 32
        key |= hash
        head = @str_heads.fetch(key, 0)
        found = head
        while found.positive?
          index = found - 1
          str = @parts.strs[index]
          return index if str[:len] == len && same_bytes?(str[:offset], pieces)

          found = @str_next[index]
        end
        index = @num_strs
        @ir.check_parts(index + 1)
        @parts.strs << { offset: @parts.bytes.bytesize, len: }
        pieces.each { @parts.bytes << it }
        @str_next << head
        @str_heads[key] = index + 1
        @num_strs += 1
        index
      end

      #: (usize at, Array[String] pieces) -> bool
      def same_bytes?(at, pieces)
        k = at
        pieces.each do |piece|
          i = 0 #: usize
          while i < piece.bytesize
            return false if @parts.bytes.getbyte(k) != piece.getbyte(i)

            i += 1
            k += 1
          end
        end
        true
      end

      # The set of `ranges`; that of all the codes has no ranges of its own.
      #
      #: (Array[C::code_range] ranges) -> usize
      def set(ranges)
        shared = ranges.size == 1 && ranges[0].first.zero? && ranges[0].last == CodeRanges::MAX_CODE
        hash = 0 #: u64
        ranges.each do |range|
          hash = ((hash * 31) + range.first) & 0xFFFF_FFFF
          hash = ((hash * 31) + range.last) & 0xFFFF_FFFF
        end
        key = ranges.size & 0xFFFF_FFFF #: u64
        key <<= 32
        key |= hash
        head = @set_heads.fetch(key, 0)
        found = head
        while found.positive?
          index = found - 1
          return index if same_set?(index, ranges, shared)

          found = @set_next[index]
        end
        unless shared
          ranges.each do |range|
            @parts.ranges << range.first
            @parts.ranges << range.last
            @num_ranges += 2
          end
        end
        index = @num_sets
        @ir.check_parts(index + 1)
        @parts.set_ends << @num_ranges
        @parts.set_shared << shared
        @set_next << head
        @set_heads[key] = index + 1
        @num_sets += 1
        index
      end

      #: (usize index, Array[C::code_range] ranges, bool shared) -> bool
      def same_set?(index, ranges, shared)
        return false if @parts.set_shared[index] != shared
        return true if shared

        at = 0 #: usize
        at = @parts.set_ends[index - 1] if index.positive?
        return false if @parts.set_ends[index] - at != 2 * ranges.size

        ranges.each do |range|
          return false if @parts.ranges[at] != range.first || @parts.ranges[at + 1] != range.last

          at += 2
        end
        true
      end

      # The string of the table of bit 0 for `a` and bit 1 for `b`, or `nil`
      # if both may succeed from each.
      #
      #: (FirstBytes::byte_set a, FirstBytes::byte_set b) -> u32?
      def peek_table(a, b)
        return nil if (a & b) == FirstBytes::ANYTHING

        @peek_tables[[a, b]] ||= str(Runtime.peek_table(a, b))
      end

      #: (u32? table) -> usize
      def peek_str(table)
        return table unless table.nil?

        cached = @all_ways
        return cached unless cached.nil?

        bytes = Array.new(Runtime::PEEK_SIZE, 3) #: Array[u8]
        all_ways = str(bytes.pack('C*'))
        @all_ways = all_ways
        all_ways
      end

      #: (usize operand, label target) -> void
      def label_operand(operand, target) = @fixups << [@last_insn, operand - 1, target]

      #: (usize at, usize operand, usize pc) -> void
      def fix(at, operand, pc) = Bytecode.put_operand(@parts.insns, at, operand, pc)

      #: (label target) -> usize
      def start_of(target)
        kind, index = target
        case kind
        when :through then @points[through(index)].start
        when :start then @points[index].start
        when :call
          start = @points[@subroutine_entries[index]].start
          @subroutine_calls[index] >= 2 ? start - 1 : start
        else @stub_starts[index]
        end
      end

      #: (usize point) -> void
      def jump(point)
        emit(Runtime::OP_JUMP, 0, 0, 0)
        label_operand(1, [:through, point])
      end

      #: (String bytes, bool forward) -> void
      def read_str(bytes, forward)
        @ops_in_block += 1
        if forward
          @strs << bytes
        else
          flush_strs
          emit(Runtime::OP_STR_BACK, str(bytes), 0, 0)
        end
      end

      #: (Array[C::code_range] ranges, bool forward) -> void
      def read_set(ranges, forward)
        emit_op(forward ? Runtime::OP_SET : Runtime::OP_SET_BACK, set(ranges), 0, 0)
      end

      #: (Array[u32] codes, usize i, bool forward) -> void
      def read_fold_str(codes, i, forward)
        fold_str = @ir.fold_str(codes)
        node = @nodes[i]
        fold = @ir.fold([node[:charset_mode], node[:case_fold][:kind], node[:case_fold][:locale]])
        emit_op(forward ? Runtime::OP_STR_FOLD : Runtime::OP_STR_FOLD_BACK, fold_str, fold, 0)
      end

      # ----------------------------------------------------------------------
      # Steps
      # ----------------------------------------------------------------------

      # The frame where the block goes on, or `nil` where it ends.
      #
      #: (usize frame) -> u32?
      def step(frame)
        task = @frames[frame].task
        nxt = @frames[frame].nxt
        forward = @frames[frame].forward
        back = @frames[frame].back
        case task
        when Build then build(task.node, nxt, forward, back)
        when ReadSet
          read_set(task.ranges, forward)
          nxt
        when ReadStr
          read_str(task.bytes, forward)
          nxt
        when ReadNothing then nxt
        when ReadFolded
          read_set(task.ranges, forward)
          read_fold_str(task.rest, task.node, forward)
          nxt
        when ReadTrie then read_trie(task.trie, task.bytes, task.shorter_first, nxt, forward, back)
        when EndCapture
          emit_op(forward ? Runtime::OP_CAPTURE_END : Runtime::OP_CAPTURE_END_BACK, task.group, 0, 0)
          nxt
        when EndAtomic
          emit_op(Runtime::OP_ATOMIC_END, task.atomic, 0, 0)
          nxt
        when EndLook
          emit_op(Runtime::OP_LOOK_END, task.look, 0, 0)
          nxt
        when EndNegLook
          flush_strs
          emit(Runtime::OP_NEG_LOOK_END, task.look, 0, 0)
          nil
        when Goto then goto(task.point)
        when RepeatEnd then repeat_end(task.repeat, task.head)
        when Optional
          optional(task.child, task.exit, task.greedy, task.left, forward, back)
        when RepeatRest
          repeat_rest(task.node, task.min, task.max, task.greedy, task.unrolled, nxt, forward, back)
        when Subroutine
          return build_capture(task.node, nxt, forward, back) if @nodes[task.node][:type] == C::NODE_TYPE_CAPTURE

          new_frame(Build.new(task.node), nxt, forward, back)
        when Return
          flush_strs
          emit(Runtime::OP_RETURN, 0, 0, 0)
          nil
        else
          flush_strs
          emit(Runtime::OP_MATCH, 0, 0, 0)
          nil
        end
      end

      #: (usize i, usize nxt, bool forward, bool back) -> u32?
      def build(i, nxt, forward, back)
        node = @nodes[i]
        case node[:type]
        when C::NODE_TYPE_LITERAL
          build_literal(i, node[:buf], forward)
          nxt
        when C::NODE_TYPE_CHAR_NAME
          build_literal(i, @strings[i], forward)
          nxt
        when C::NODE_TYPE_CHAR_TYPE
          read_set(@ranges[i], forward)
          nxt
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
          return push_ways(sequence_ways(i, forward), nxt, forward, back) unless @sequences[i].empty?

          read_set(@ranges[i], forward)
          nxt
        when C::NODE_TYPE_DOT
          if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE)
            emit_op(forward ? Runtime::OP_ANY : Runtime::OP_ANY_BACK, 0, 0, 0)
          else
            emit_op(forward ? Runtime::OP_ANY_BUT_NEWLINE : Runtime::OP_ANY_BUT_NEWLINE_BACK, 0, 0, 0)
          end
          nxt
        when C::NODE_TYPE_GRAPHEME_CLUSTER
          emit_op(forward ? Runtime::OP_GRAPHEME_CLUSTER : Runtime::OP_GRAPHEME_CLUSTER_BACK, node[:charset_mode], 0, 0)
          nxt
        when C::NODE_TYPE_NEWLINE then build_newline(nxt, forward, back)
        when C::NODE_TYPE_ASSERTION then build_assertion(i, nxt, back)
        when C::NODE_TYPE_QUANTIFIER then build_quantifier(i, nxt, forward, back)
        when C::NODE_TYPE_CAPTURE
          return call_subroutine(node[:capture_num], nxt, forward) if nested_call?(i)

          build_capture(i, nxt, forward, back)
        when C::NODE_TYPE_GROUP then child?(i) ? new_frame(Build.new(i + 1), nxt, forward, back) : nxt
        when C::NODE_TYPE_ATOMIC
          after = begin_atomic(nxt, forward, back)
          child?(i) ? new_frame(Build.new(i + 1), after, forward, back) : after
        when C::NODE_TYPE_BACK_REF
          build_back_ref(i, forward)
          nxt
        when C::NODE_TYPE_CALL then call_subroutine(node[:capture_num], nxt, forward)
        when C::NODE_TYPE_KEEP
          emit_op(Runtime::OP_KEEP, 0, 0, 0)
          nxt
        when C::NODE_TYPE_CONCAT
          collect_children(i)
          frame = nxt
          @children.size.times do |k|
            frame = new_frame(Build.new(@children[forward ? @children.size - 1 - k : k]), frame, forward, back)
          end
          frame
        else push_ways(alt_ways(i), nxt, forward, back)
        end
      end

      #: (usize nxt, bool forward, bool back) -> u32?
      def build_newline(nxt, forward, back)
        after = begin_atomic(nxt, forward, back)
        push_ways([ReadStr.new(@reads.crlf), ReadSet.new(@reads.newlines)], after, forward, back)
      end

      #: (usize i, String buf, bool forward) -> void
      def build_literal(i, buf, forward)
        if @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          build_folded_literal(i, forward)
        else
          read_str(buf, forward)
        end
      end

      #: (usize i, bool forward) -> void
      def build_folded_literal(i, forward)
        parts = @literal_parts[i]
        parts.size.times do |k|
          part = forward ? parts[k] : parts[parts.size - 1 - k]
          if @reads.folded_from_others?(part.first, i)
            read_fold_str(part, i, forward)
          else
            read_str(@reads.encode_all(part), forward)
          end
        end
      end

      #: (usize nxt, bool forward, bool back) -> usize
      def begin_atomic(nxt, forward, back)
        atomic = @ir.new_atomic
        emit_op(Runtime::OP_ATOMIC_BEGIN, atomic, 0, 0)
        new_frame(EndAtomic.new(atomic), nxt, forward, back)
      end

      #: (usize i, usize nxt, bool forward, bool back) -> usize
      def build_capture(i, nxt, forward, back)
        num = @nodes[i][:capture_num]
        after = nxt
        if num.positive?
          emit_op(Runtime::OP_CAPTURE_BEGIN, num, 0, 0)
          after = new_frame(EndCapture.new(num), nxt, forward, back)
        end
        child?(i) ? new_frame(Build.new(i + 1), after, forward, back) : after
      end

      #: (usize i, bool forward) -> void
      def build_back_ref(i, forward)
        node = @nodes[i]
        groups = @ir.group_list(TreeReads.descending(node[:capture_nums]))
        if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_DEPTH)
          level = level_of(i)
          if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
            fold = @ir.fold([node[:charset_mode], node[:case_fold][:kind], node[:case_fold][:locale]])
            emit_op(forward ? Runtime::OP_BACK_REF_LEVEL_FOLD : Runtime::OP_BACK_REF_LEVEL_FOLD_BACK, groups, fold, level)
          else
            emit_op(forward ? Runtime::OP_BACK_REF_LEVEL : Runtime::OP_BACK_REF_LEVEL_BACK, groups, level, 0)
          end
        elsif node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          fold = @ir.fold([node[:charset_mode], node[:case_fold][:kind], node[:case_fold][:locale]])
          emit_op(forward ? Runtime::OP_BACK_REF_FOLD : Runtime::OP_BACK_REF_FOLD_BACK, groups, fold, 0)
        else
          emit_op(forward ? Runtime::OP_BACK_REF : Runtime::OP_BACK_REF_BACK, groups, 0, 0)
        end
      end

      # In two's complement.
      #
      #: (usize i) -> u32
      def level_of(i)
        depth = @nodes[i][:depth]
        depth.negative? ? depth + 0x1_0000_0000 : depth
      end

      #: (usize i, usize nxt, bool back) -> u32?
      def build_assertion(i, nxt, back)
        node = @nodes[i]
        case node[:assertion_type]
        when C::ASSERTION_TYPE_BEGIN_OF_LINE then emit_op(Runtime::OP_BEGIN_LINE, 0, 0, 0)
        when C::ASSERTION_TYPE_END_OF_LINE then emit_op(Runtime::OP_END_LINE, 0, 0, 0)
        when C::ASSERTION_TYPE_BEGIN_OF_STRING then emit_op(Runtime::OP_BEGIN_STRING, 0, 0, 0)
        when C::ASSERTION_TYPE_END_OF_STRING_STRICT then emit_op(Runtime::OP_END_STRING, 0, 0, 0)
        when C::ASSERTION_TYPE_END_OF_STRING_LOOSE then emit_op(Runtime::OP_END_STRING_LOOSE, 0, 0, 0)
        when C::ASSERTION_TYPE_END_OF_PREVIOUS_MATCH then emit_op(Runtime::OP_END_PREVIOUS_MATCH, 0, 0, 0)
        when C::ASSERTION_TYPE_WORD_BOUNDARY, C::ASSERTION_TYPE_NON_WORD_BOUNDARY
          word = set(@char_sets.word(node[:charset_mode], node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IS_ASCII_ONLY)))
          boundary = node[:assertion_type] == C::ASSERTION_TYPE_WORD_BOUNDARY
          emit_op(boundary ? Runtime::OP_WORD_BOUNDARY : Runtime::OP_NOT_WORD_BOUNDARY, word, 0, 0)
        when C::ASSERTION_TYPE_GRAPHEME_BOUNDARY then emit_op(Runtime::OP_GRAPHEME_BOUNDARY, node[:charset_mode], 0, 0)
        when C::ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY then emit_op(Runtime::OP_NOT_GRAPHEME_BOUNDARY, node[:charset_mode], 0, 0)
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD then return build_lookaround(i, true, true, nxt, back)
        when C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD then return build_lookaround(i, true, false, nxt, back)
        when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND then return build_lookaround(i, false, true, nxt, back)
        when C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND then return build_lookaround(i, false, false, nxt, back)
        end
        nxt
      end

      # A PEEK tells nothing if the matching after it fails from each byte it
      # fails at.
      #
      #: (usize i, bool look_forward, bool positive, usize nxt, bool back) -> u32?
      def build_lookaround(i, look_forward, positive, nxt, back)
        peek = @peeks[i]
        unless peek.nil?
          @ops_in_block += 1
          unless !terminator_back?(nxt) && FirstByteSets.table_bits(peek).allbits?(@frames[nxt].first_bytes)
            flush_strs
            emit(Runtime::OP_PEEK, str(peek), 0, 0)
          end
          return nxt
        end

        look = @ir.new_look(positive, false, !look_forward)
        inner_back = back || !look_forward
        if positive
          emit_op(Runtime::OP_LOOK_BEGIN, look, 0, 0)
          after = new_frame(EndLook.new(look), nxt, look_forward, inner_back)
          return child?(i) ? new_frame(Build.new(i + 1), after, look_forward, inner_back) : after
        end

        end_frame = new_frame(EndNegLook.new(look), MATCH_FRAME, look_forward, inner_back)
        body_frame = child?(i) ? new_frame(Build.new(i + 1), end_frame, look_forward, inner_back) : end_frame
        body = new_point(body_frame, false)
        after = new_point(nxt, false)
        flush_strs
        emit(Runtime::OP_NEG_LOOK_BEGIN, look, 0, 0)
        label_operand(2, [:start, after])
        @pending << after
        enter(body)
      end

      # ----------------------------------------------------------------------
      # Branches
      # ----------------------------------------------------------------------

      #: (Array[task] ways, usize nxt, bool forward, bool back) -> u32?
      def push_ways(ways, nxt, forward, back)
        return new_frame(ways[0], nxt, forward, back) if ways.size == 1

        if ways.empty?
          flush_strs
          emit(Runtime::OP_FAIL, 0, 0, 0)
          return nil
        end

        join = new_point(nxt, !@frames[nxt].sure)
        to_join = new_frame(Goto.new(join), MATCH_FRAME, forward, back)
        entries = ways.map { new_point(new_frame(it, to_join, forward, back), false) }
        split(entries, back)
      end

      #: (usize trie, String bytes, bool shorter_first, usize nxt, bool forward, bool back) -> u32?
      def read_trie(trie, bytes, shorter_first, nxt, forward, back)
        read_str(bytes, forward)
        ways = [] #: Array[task]
        terminal = @reads.trie_terminal?(trie)
        ways << ReadNothing.new if terminal && shorter_first
        @reads.trie_ways(trie, forward).each { |child, way_bytes| ways << ReadTrie.new(child, way_bytes, shorter_first) }
        ways << ReadNothing.new if terminal && !shorter_first
        push_ways(ways, nxt, forward, back)
      end

      # The block ends with a choice of `targets`, in the order of the
      # priority, and goes on at the first.
      #
      #: (Array[usize] targets, bool back) -> u32?
      def split(targets, back)
        flush_strs
        rest = [] #: Array[FirstBytes::byte_set]
        unless back
          rest = Array.new(targets.size + 1, 0)
          k = targets.size
          while k.positive?
            k -= 1
            rest[k] = rest[k + 1] | @points[targets[k]].first_bytes
          end
        end
        k = targets.size
        while k > 1
          k -= 1
          @pending << targets[k]
        end
        first = targets[0]
        return loop_peek(targets, rest) if targets.size == 2 && @points[first].placed && !@points[targets[1]].placed &&
                                           memo_only?

        choose(targets, 0, rest)
        if @points[first].placed
          jump(first)
          return nil
        end

        enter(first)
      end

      # Drops the MEMO at the end of the instructions.
      #
      #: () -> void
      def drop_memo
        @num_units -= 1
        @parts.insns.pop
      end

      # Whether the block has nothing but its MEMO yet.
      #
      #: () -> bool
      def memo_only?
        memo = @memo_insn
        !memo.nil? && memo + 1 == @num_units
      end

      # A memo location whose block has nothing but a choice of a block before
      # and the next one is a LOOP_PEEK.
      #
      #: (Array[usize] targets, Array[FirstBytes::byte_set] rest) -> usize
      def loop_peek(targets, rest)
        drop_memo
        @memo_insn = nil
        table = nil #: u32?
        table = peek_table(@points[targets[0]].first_bytes, rest[1]) unless rest.empty?
        emit(Runtime::OP_LOOP_PEEK, peek_str(table), 0, Runtime::NO_MEMO)
        label_operand(2, [:through, targets[0]])
        @pending.pop
        enter(targets[1])
      end

      # The stub of the branches after the next one shares `rest` and
      # `targets`, so that a choice takes the memory and the time of its branches.
      #
      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest) -> void
      def choose(targets, from, rest)
        target = [:through, targets[from + 1]] #: label
        unless targets.size - from == 2
          @stubs << [targets, from + 1, rest]
          target = [:stub, @stubs.size - 1]
        end
        table = nil #: u32?
        table = peek_table(@points[targets[from]].first_bytes, rest[from + 1]) unless rest.empty?
        if table.nil?
          emit(Runtime::OP_PUSH, 0, 0, 0)
          label_operand(1, target)
        else
          emit(Runtime::OP_SPLIT_PEEK, table, 0, 0)
          label_operand(2, target)
        end
      end

      #: () -> void
      def emit_stubs
        i = 0 #: usize
        while i < @stubs.size
          targets, from, rest = @stubs[i]
          @stub_starts << @num_units
          choose(targets, from, rest)
          emit(Runtime::OP_JUMP, 0, 0, 0)
          label_operand(1, [:start, targets[from]])
          i += 1
        end
      end

      # The block ends with a jump to `point`; an empty block is the same as
      # `point`, and so is its memo location.
      #
      #: (usize point) -> u32?
      def goto(point)
        flush_strs
        if @ops_in_block.zero?
          @points[@current].through = point
          unless @memo_insn.nil?
            drop_memo
            @num_places -= 1
            @memo_insn = nil
            @points[point].place = true unless @points[point].placed
          end
        end
        if @points[point].placed
          jump(point)
          return nil
        end
        return enter(point) unless @points[point].head

        head = @loops[@points[point].loop]
        repeat = head.repeat
        return enter_repeat_head(point, head, repeat) unless repeat.nil?

        char_set = head.char_set
        return enter_char_loop(point, head, char_set) unless char_set.nil?
        return enter_loop_head(point, head) if head.waiting

        @loops[@points[point].loop].waiting = true
        jump(point)
        enter(head.body)
      end

      # ----------------------------------------------------------------------
      # Repetitions
      # ----------------------------------------------------------------------

      #: (usize i, usize nxt, bool forward, bool back) -> u32?
      def build_quantifier(i, nxt, forward, back)
        return nxt if @rewrites.vacant?(i)

        index, min = @rewrites.reduce_nested(i)
        node = @nodes[index]
        max = FlatNodes.upper_bound(node)
        greedy = node[:quantifier_type] != C::QUANTIFIER_TYPE_RELUCTANT
        after = nxt
        after = begin_atomic(nxt, forward, back) if node[:quantifier_type] == C::QUANTIFIER_TYPE_POSSESSIVE
        child = index + 1
        return repeat_rest(index, min, max, greedy, false, after, forward, back) unless @rewrites.unrolled?(child, min)

        frame = new_frame(RepeatRest.new(index, 0, max.nil? ? nil : max - min, greedy, true), after, forward, back)
        min.times { frame = new_frame(Build.new(child), frame, forward, back) }
        frame
      end

      #: (usize node, u32 min, u32? max, bool greedy, bool unrolled, usize nxt, bool forward, bool back) -> u32?
      def repeat_rest(node, min, max, greedy, unrolled, nxt, forward, back)
        return nxt if unrolled && !max.nil? && max.zero?

        child = node + 1
        case @rewrites.rest_kind(child, min, max)
        when TreeRewrites::UNCOUNTED then uncounted_loop(child, greedy, nxt, forward, back)
        when TreeRewrites::OPTIONALS
          count = 0 #: u32
          count = max unless max.nil?
          exit_point = new_point(nxt, count.positive? && !@frames[nxt].sure)
          return goto(exit_point) if count.zero?

          optional(child, exit_point, greedy, count, forward, back)
        else counted_repeat(child, min, max, greedy, nxt, forward, back)
        end
      end

      #: (usize child, usize exit_point, bool greedy, u32 left, bool forward, bool back) -> u32?
      def optional(child, exit_point, greedy, left, forward, back)
        after =
          if left > 1
            new_frame(Optional.new(child, exit_point, greedy, left - 1), MATCH_FRAME, forward, back)
          else
            new_frame(Goto.new(exit_point), MATCH_FRAME, forward, back)
          end
        body = new_point(new_frame(Build.new(child), after, forward, back), false)
        split(greedy ? [body, exit_point] : [exit_point, body], back)
      end

      #: (usize child, bool greedy, usize nxt, bool forward, bool back) -> u32?
      def uncounted_loop(child, greedy, nxt, forward, back)
        exit_point = new_point(nxt, false)
        char_set = greedy && !back ? lone_set(child) : nil
        index = @loops.size
        @loops << Loop.new(0, exit_point, greedy, nil, char_set, back, false)
        head = new_head(@own[child] | @points[exit_point].first_bytes, true, index)
        body_frame = new_frame(Build.new(child), new_frame(Goto.new(head), MATCH_FRAME, forward, back), forward, back)
        @loops[index].body = new_point(body_frame, false)
        goto(head)
      end

      #: (usize child, u32 min, u32? max, bool greedy, usize nxt, bool forward, bool back) -> u32?
      def counted_repeat(child, min, max, greedy, nxt, forward, back)
        checks_empty = @nullable.nullable?(child)
        repeat = @ir.new_repeat(min, max, checks_empty, false)
        @repeat_exit_points << 0
        emit_op(Runtime::OP_REPEAT_INIT, repeat, 0, 0) if checks_empty || !min.zero? || !max.nil?
        incoming = 1 #: usize
        incoming += 1 if !max.nil? && max > min
        incoming += 1 if checks_empty
        exit_point = new_point(nxt, incoming >= 2 && !@frames[nxt].sure)
        index = @loops.size
        @loops << Loop.new(0, exit_point, greedy, repeat, nil, back, false)
        fixed = !max.nil? && max == min
        head = new_head(@own[child] | @points[exit_point].first_bytes, !fixed, index)
        body_frame = new_frame(Build.new(child), new_frame(RepeatEnd.new(repeat, head), MATCH_FRAME, forward, back),
                               forward, back)
        @loops[index].body = new_point(body_frame, false)
        goto(head)
      end

      #: (usize head, Loop loop, usize char_set) -> usize
      def enter_char_loop(head, loop, char_set)
        place(head)
        table = peek_table(@points[loop.body].first_bytes, @points[loop.exit].first_bytes)
        emit(Runtime::OP_LOOP_SET, char_set, peek_str(table), Runtime::NO_MEMO)
        enter(loop.exit)
      end

      # The head of a loop that counts nothing is after its body.
      #
      #: (usize head, Loop loop) -> usize
      def enter_loop_head(head, loop)
        place(head)
        body_first = @points[loop.body].first_bytes
        exit_first = @points[loop.exit].first_bytes
        if loop.greedy
          table = nil #: u32?
          table = peek_table(body_first, exit_first) unless loop.backward
          emit(Runtime::OP_LOOP_PEEK, peek_str(table), 0, Runtime::NO_MEMO)
          label_operand(2, [:through, loop.body])
        else
          emit(Runtime::OP_MEMO, Runtime::NO_MEMO, 0, 0)
          rest = [] #: Array[FirstBytes::byte_set]
          rest = [exit_first | body_first, body_first, 0] unless loop.backward
          choose([loop.exit, loop.body], 0, rest)
        end
        enter(loop.exit)
      end

      #: (usize head, Loop loop, usize repeat) -> usize
      def enter_repeat_head(head, loop, repeat)
        place(head)
        emit(loop.greedy ? Runtime::OP_REPEAT_GREEDY : Runtime::OP_REPEAT_RELUCTANT, repeat, Runtime::NO_MEMO, 0)
        @repeat_exit_points[repeat] = loop.exit
        emit(Runtime::OP_LOOP_ENTER, repeat, 0, 0)
        @pending << loop.exit
        enter(loop.body)
      end

      #: (usize repeat, usize head) -> u32?
      def repeat_end(repeat, head)
        flush_strs
        emit(Runtime::OP_REPEAT_END, repeat, 0, 0)
        label_operand(2, [:start, head])
        exit_point = @loops[@points[head].loop].exit
        return nil if @points[exit_point].placed

        enter(exit_point)
      end
    end
  end
end
