# frozen_string_literal: true

module Naraku
  class Compiler
    # Lowers a tree to the program of a fast compile that `Builder` and
    # `Lowering` make, without the IR.
    class TreeLowering # :nodoc:
      # @rbs!
      #   type label_kind = :through | :start | :stub
      #
      #   %a{fields: kind index}
      #   type label = [label_kind, usize]
      #
      #   %a{fields: insn operand label}
      #   type fixup = [usize, usize, label]
      #
      #   %a{fields: targets from rest}
      #   type stub = [Array[usize], usize, Array[FirstBytes::byte_set]]

      Build = Data.define(
        :node #: usize
      )

      ReadSet = Data.define(
        :ranges #: Array[C::range]
      )

      ReadStr = Data.define(
        :bytes #: String
      )

      ReadNothing = Data.define

      ReadFolded = Data.define(
        :ranges, #: Array[C::range]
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

      # @rbs!
      #   type task = Build | ReadSet | ReadStr | ReadNothing | ReadFolded | ReadTrie | EndCapture | EndAtomic | EndLook
      #             | EndNegLook | Goto | RepeatEnd | Optional | RepeatRest | Match

      # What a node reads first and lets pass to what follows it, in the
      # bytes and in the units.
      Facts = Struct.new(
        :own, #: FirstBytes::byte_set
        :pass, #: FirstBytes::byte_set
        :unit_own, #: FirstBytes::byte_set
        :unit_pass, #: FirstBytes::byte_set
        :sure, #: bool
        :term, #: u8
        :ops #: u8
      )

      # `repeat` is `nil` for a loop that counts nothing, and `char_set` is the
      # set of a loop of a character.
      Loop = Struct.new(
        :body, #: usize
        :exit, #: usize
        :greedy, #: bool
        :repeat, #: usize?
        :char_set, #: usize?
        :backward, #: bool
        :waiting #: bool
      )

      # The terminators of a node in a forward region: none, the first in a
      # forward region, or the first in a lookbehind.
      PURE = 0 #: u8
      TERMINATED = 1 #: u8
      BACKWARD = 2 #: u8

      UNCOUNTED = 0 #: u8
      OPTIONALS = 1 #: u8
      COUNTED = 2 #: u8

      MATCH_FRAME = 0 #: usize

      attr_reader :ir #: IR
      attr_reader :insns #: Array[Lowering::insn]
      attr_reader :num_units #: usize
      attr_reader :repeat_exits #: Array[usize]
      attr_reader :num_places #: usize
      attr_reader :prefilter #: Prefilter::fields

      # @rbs @tree: Tree
      # @rbs @enc: C::Encoding
      # @rbs @folds: CaseFolds
      # @rbs @char_sets: CharSets
      # @rbs @nullable: Nullable
      # @rbs @rewrites: TreeRewrites
      # @rbs @reads: TreeReads
      # @rbs @inlined: Array[bool]
      # @rbs @bits: FirstByteSets
      # @rbs @unit_bits: FirstByteSets
      # @rbs @units: bool
      # @rbs @own: Array[FirstBytes::byte_set]
      # @rbs @pass: Array[FirstBytes::byte_set]
      # @rbs @unit_own: Array[FirstBytes::byte_set]
      # @rbs @unit_pass: Array[FirstBytes::byte_set]
      # @rbs @sure: Array[bool]
      # @rbs @terms: Array[u8]
      # @rbs @ops: Array[u8]
      # @rbs @changed: bool
      # @rbs @ranges: Array[Array[C::range]]
      # @rbs @sequences: Array[Array[Array[u32]]]
      # @rbs @strings: Array[String]
      # @rbs @literal_parts: Array[Array[Array[u32]]]
      # @rbs @peeks: Array[String?]
      # @rbs @alt_ways: Array[Array[task]]
      # @rbs @reduced: Array[usize]
      # @rbs @reduced_mins: Array[u32]
      # @rbs @frame_tasks: Array[task]
      # @rbs @frame_nexts: Array[usize]
      # @rbs @frame_firsts: Array[FirstBytes::byte_set]
      # @rbs @frame_sures: Array[bool]
      # @rbs @frame_forwards: Array[bool]
      # @rbs @frame_backs: Array[bool]
      # @rbs @frame_term_backs: Array[u8]
      # @rbs @point_frames: Array[usize]
      # @rbs @point_firsts: Array[FirstBytes::byte_set]
      # @rbs @point_sures: Array[bool]
      # @rbs @point_places: Array[bool]
      # @rbs @point_placed: Array[bool]
      # @rbs @point_starts: Array[usize]
      # @rbs @point_throughs: Array[usize]
      # @rbs @point_heads: Array[bool]
      # @rbs @point_loops: Array[usize]
      # @rbs @loops: Array[Loop]
      # @rbs @pending: Array[usize]
      # @rbs @current: usize
      # @rbs @ops_in_block: usize
      # @rbs @memo_insn: usize?
      # @rbs @strs: Array[usize]
      # @rbs @fixups: Array[fixup]
      # @rbs @stubs: Array[stub]
      # @rbs @stub_starts: Array[usize]
      # @rbs @repeat_exit_points: Array[usize]
      # @rbs @peek_tables: Hash[Lowering::peek_ways, usize]

      #: (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, Array[bool] inlined) -> void
      def initialize(tree, enc, encoding_cache, inlined)
        @tree = tree
        @enc = enc
        names = Names.new(enc)
        @folds = CaseFolds.new(enc, encoding_cache)
        @char_sets = CharSets.new(enc, encoding_cache, names, @folds)
        @nullable = Nullable.new(tree)
        @rewrites = TreeRewrites.new(tree, enc, @char_sets, @nullable)
        @reads = TreeReads.new(tree, enc, names, @folds)
        @inlined = inlined
        @bits = FirstByteSets.new(enc, @folds, false)
        @unit_bits = FirstByteSets.new(enc, @folds, true)
        @units = FirstBytes.units?(enc)
        n = tree.nodes.size
        @own = Array.new(n, 0)
        @pass = Array.new(n, 0)
        @unit_own = Array.new(n, 0)
        @unit_pass = Array.new(n, 0)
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
        @reduced = Array.new(n, 0)
        @reduced_mins = Array.new(n, 0)
        @ir = IR.new
        @insns = []
        @num_units = 0
        @repeat_exits = []
        @num_places = 0
        @prefilter = Prefilter.none
        @frame_tasks = []
        @frame_nexts = []
        @frame_firsts = []
        @frame_sures = []
        @frame_forwards = []
        @frame_backs = []
        @frame_term_backs = []
        @point_frames = []
        @point_firsts = []
        @point_sures = []
        @point_places = []
        @point_placed = []
        @point_starts = []
        @point_throughs = []
        @point_heads = []
        @point_loops = []
        @loops = []
        @pending = []
        @current = 0
        @ops_in_block = 0
        @memo_insn = nil
        @strs = []
        @fixups = []
        @stubs = []
        @stub_starts = []
        @repeat_exit_points = []
        @peek_tables = {}
      end

      # The calls to expand, or `nil` for a pattern that needs the IR.
      #
      #: (Tree tree) -> Array[bool]?
      def self.calls_of(tree)
        nodes = tree.nodes
        behind_end = 0 #: usize
        calls = false
        nodes.each_with_index do |node, i|
          case node.type
          when C::NODE_TYPE_CONDITIONAL, C::NODE_TYPE_ABSENCE then return nil
          when C::NODE_TYPE_BACK_REF then return nil if node.has_depth
          when C::NODE_TYPE_CHAR_CLASS, C::NODE_TYPE_CHAR_PROP then return nil if node.class_sets
          when C::NODE_TYPE_CALL
            return nil if i < behind_end

            calls = true
          when C::NODE_TYPE_ASSERTION
            case node.assertion_type
            when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND, C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND
              behind_end = [behind_end, node.subtree_end].max
            when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
              return nil if i < behind_end
            end
          end
        end
        return Array.new(nodes.size, false) unless calls

        inlined = InlinedCalls.new(tree).find
        nodes.each_with_index { |node, i| return nil if node.type == C::NODE_TYPE_CALL && !inlined[i] }
        inlined
      end

      #: (u32 num_captures) -> void
      def lower(num_captures)
        @ir.num_captures = num_captures
        analyze
        @frame_tasks << Match.new
        @frame_nexts << MATCH_FRAME
        @frame_firsts << FirstBytes::ANYTHING
        @frame_sures << true
        @frame_forwards << true
        @frame_backs << false
        @frame_term_backs << PURE
        @pending << new_point(new_frame(Build.new(0), MATCH_FRAME, true, false), false)
        until @pending.empty?
          point = @pending.pop
          next if @point_placed[point]

          current = enter(point) #: usize?
          loop do
            frame = current
            break if frame.nil?

            current = step(frame)
          end
        end
        emit_stubs
        @fixups.each { |at, operand, target| fix(at, operand, start_of(target)) }
        @repeat_exit_points.each { @repeat_exits << @point_starts[it] }
        first_unit = @units ? @unit_own[0] | @unit_pass[0] : 0 #: FirstBytes::byte_set
        @prefilter = Prefilter.of_first_bytes(@ir, @own[0] | @pass[0], @units, first_unit)
      end

      private

      # ----------------------------------------------------------------------
      # The facts of the nodes
      # ----------------------------------------------------------------------

      # From the last node; again while a call takes the facts of a group
      # before it.
      #
      #: () -> void
      def analyze
        n = @tree.nodes.size
        calls = @inlined.include?(true)
        loop do
          @changed = false
          n.times { |k| store(n - 1 - k, facts_of(n - 1 - k)) }
          break unless calls && @changed
        end
      end

      #: (usize i, Facts facts) -> void
      def store(i, facts)
        if @own[i] != facts.own || @pass[i] != facts.pass || @unit_own[i] != facts.unit_own ||
           @unit_pass[i] != facts.unit_pass || @sure[i] != facts.sure || @terms[i] != facts.term || @ops[i] != facts.ops
          @changed = true
        end
        @own[i] = facts.own
        @pass[i] = facts.pass
        @unit_own[i] = facts.unit_own
        @unit_pass[i] = facts.unit_pass
        @sure[i] = facts.sure
        @terms[i] = facts.term
        @ops[i] = facts.ops
      end

      #: (usize i) -> Facts
      def facts_of(i)
        node = @tree.nodes[i]
        case node.type
        when C::NODE_TYPE_LITERAL then literal_facts(i, node.buf)
        when C::NODE_TYPE_CHAR_NAME
          @strings[i] = @reads.char_name_bytes(i)
          literal_facts(i, @strings[i])
        when C::NODE_TYPE_CHAR_TYPE
          @ranges[i] = @char_sets.of_node(@tree, i)
          set_facts(@ranges[i])
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS then class_facts(i)
        when C::NODE_TYPE_DOT
          return read_facts(FirstBytes::ALL_BYTES, FirstBytes::ALL_BYTES) if node.allows_newline

          read_facts(@bits.any_but_newline, @unit_bits.any_but_newline)
        when C::NODE_TYPE_GRAPHEME_CLUSTER then read_facts(FirstBytes::ALL_BYTES, FirstBytes::ALL_BYTES)
        when C::NODE_TYPE_NEWLINE
          crlf = @reads.crlf
          newlines = @reads.newlines
          Facts.new(@bits.str(crlf) | @bits.set(newlines), 0, @unit_bits.str(crlf) | @unit_bits.set(newlines), 0, false,
                    TERMINATED, 2)
        when C::NODE_TYPE_ASSERTION then assertion_facts(i)
        when C::NODE_TYPE_QUANTIFIER then quantifier_facts(i)
        when C::NODE_TYPE_CAPTURE
          node.capture_num.positive? ? with_ops(child_facts(i), 2) : child_facts(i)
        when C::NODE_TYPE_GROUP then child_facts(i)
        when C::NODE_TYPE_ATOMIC then atomic(child_facts(i))
        when C::NODE_TYPE_BACK_REF then read_facts(FirstBytes::ANYTHING, FirstBytes::ANYTHING)
        when C::NODE_TYPE_CALL then copy_facts(@tree.groups[node.capture_num])
        when C::NODE_TYPE_KEEP then Facts.new(0, FirstBytes::ANYTHING, 0, FirstBytes::ANYTHING, true, PURE, 1)
        when C::NODE_TYPE_CONCAT then concat_facts(i)
        else ways_facts(alt_ways(i))
        end
      end

      #: () -> Facts
      def empty_facts = Facts.new(0, FirstBytes::ANYTHING, 0, FirstBytes::ANYTHING, true, PURE, 0)

      #: (FirstBytes::byte_set own, FirstBytes::byte_set unit_own) -> Facts
      def read_facts(own, unit_own) = Facts.new(own, 0, unit_own, 0, false, PURE, 1)

      #: (Facts facts, u8 ops) -> Facts
      def with_ops(facts, ops)
        Facts.new(facts.own, facts.pass, facts.unit_own, facts.unit_pass, facts.sure, facts.term, add_ops(facts.ops, ops))
      end

      #: (Array[C::range] ranges) -> Facts
      def set_facts(ranges) = read_facts(@bits.set(ranges), @unit_bits.set(ranges))

      #: (usize i) -> Facts
      def copy_facts(i) = Facts.new(@own[i], @pass[i], @unit_own[i], @unit_pass[i], @sure[i], @terms[i], @ops[i])

      #: (usize i) -> Facts
      def child_facts(i) = child?(i) ? copy_facts(i + 1) : empty_facts

      #: (u8 a, u8 b) -> u8
      def add_ops(a, b) = [a + b, 2].min

      # The node `i` followed by what `facts` are of.
      #
      #: (Facts facts, usize i) -> Facts
      def prepend(facts, i)
        Facts.new(@own[i] | (facts.own & @pass[i]), facts.pass & @pass[i], @unit_own[i] | (facts.unit_own & @unit_pass[i]),
                  facts.unit_pass & @unit_pass[i], facts.sure && @sure[i], @terms[i] == PURE ? facts.term : @terms[i],
                  add_ops(facts.ops, @ops[i]))
      end

      #: (Facts facts) -> Facts
      def atomic(facts)
        Facts.new(facts.own | facts.pass, 0, facts.unit_own | facts.unit_pass, 0, facts.sure, facts.term,
                  add_ops(facts.ops, 2))
      end

      #: (usize i, String buf) -> Facts
      def literal_facts(i, buf)
        return read_facts(@bits.str(buf), @unit_bits.str(buf)) unless @tree.nodes[i].ignore_case

        parts = @reads.literal_parts(i, buf)
        @literal_parts[i] = parts
        return empty_facts if parts.empty?

        first = parts.first
        ops = parts.size > 1 ? 2 : 1 #: u8
        if @reads.folded_from_others?(first.first, i)
          node = @tree.nodes[i]
          return Facts.new(@bits.fold_str(first, node.charset_mode, node.case_fold), 0,
                           @unit_bits.fold_str(first, node.charset_mode, node.case_fold), 0, false, PURE, ops)
        end

        bytes = @reads.encode_all(first)
        Facts.new(@bits.str(bytes), 0, @unit_bits.str(bytes), 0, false, PURE, ops)
      end

      #: (usize i) -> Facts
      def class_facts(i)
        if @tree.nodes[i].ignore_case
          ranges, sequences = @char_sets.ignore_case(@tree, i)
          @ranges[i] = ranges
          @sequences[i] = sequences
        else
          @ranges[i] = @char_sets.of_node(@tree, i)
          @sequences[i] = @char_sets.strings(@tree, i)
        end
        return set_facts(@ranges[i]) if @sequences[i].empty?

        ways_facts(sequence_ways(i, @ranges[i], @sequences[i], true, true))
      end

      #: (Array[task] ways) -> Facts
      def ways_facts(ways)
        return set_facts([]) if ways.empty?
        return task_facts(ways[0]) if ways.size == 1

        own = 0 #: FirstBytes::byte_set
        pass = 0 #: FirstBytes::byte_set
        unit_own = 0 #: FirstBytes::byte_set
        unit_pass = 0 #: FirstBytes::byte_set
        ways.each do |way|
          facts = task_facts(way)
          own |= facts.own
          pass |= facts.pass
          unit_own |= facts.unit_own
          unit_pass |= facts.unit_pass
        end
        Facts.new(own, pass, unit_own, unit_pass, false, TERMINATED, 2)
      end

      #: (task task) -> Facts
      def task_facts(task)
        case task
        when Build then copy_facts(task.node)
        when ReadSet then set_facts(task.ranges)
        when ReadFolded then with_ops(set_facts(task.ranges), 1)
        when ReadTrie
          Facts.new(@bits.str(task.bytes), 0, @unit_bits.str(task.bytes), 0, false, trie_term(task.trie), 2)
        else empty_facts
        end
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
        node = @tree.nodes[i]
        case node.assertion_type
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
          peek = @rewrites.byte_peek(i)
          @peeks[i] = peek
          return Facts.new(0, FirstByteSets.table_bits(peek), 0, FirstBytes::ANYTHING, false, PURE, 1) unless peek.nil?
          if node.assertion_type == C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD
            return Facts.new(0, FirstBytes::ANYTHING, 0, FirstBytes::ANYTHING, false, TERMINATED, 2)
          end

          facts = child_facts(i)
          Facts.new(0, facts.own | facts.pass, 0, facts.unit_own | facts.unit_pass, facts.sure, facts.term,
                    add_ops(facts.ops, 2))
        when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND
          facts = child_facts(i)
          term = facts.term == PURE ? PURE : BACKWARD
          Facts.new(0, FirstBytes::ANYTHING, 0, FirstBytes::ANYTHING, facts.sure, term, add_ops(facts.ops, 2))
        when C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND
          Facts.new(0, FirstBytes::ANYTHING, 0, FirstBytes::ANYTHING, false, TERMINATED, 2)
        else Facts.new(0, FirstBytes::ANYTHING, 0, FirstBytes::ANYTHING, false, PURE, 1)
        end
      end

      #: (usize i) -> Facts
      def quantifier_facts(i)
        index, min = @rewrites.reduce_nested(i)
        @reduced[i] = index
        @reduced_mins[i] = min
        node = @tree.nodes[index]
        max = node.upper_bound
        child = index + 1
        if unrolled?(child, min)
          facts = rest_facts(child, 0, max.nil? ? nil : max - min, true)
          min.times { facts = prepend(facts, child) }
        else
          facts = rest_facts(child, min, max, false)
        end
        node.quantifier_type == C::QUANTIFIER_TYPE_POSSESSIVE ? atomic(facts) : facts
      end

      #: (usize child, u32 min, u32? max, bool unrolled) -> Facts
      def rest_facts(child, min, max, unrolled)
        return empty_facts if unrolled && !max.nil? && max.zero?
        if !max.nil? && max.zero? && rest_kind(child, min, max) == OPTIONALS
          return Facts.new(0, FirstBytes::ANYTHING, 0, FirstBytes::ANYTHING, true, TERMINATED, 0)
        end

        Facts.new(@own[child], FirstBytes::ANYTHING, @unit_own[child], FirstBytes::ANYTHING, false, TERMINATED, 2)
      end

      #: (usize i) -> Facts
      def concat_facts(i)
        facts = empty_facts
        children = children_of(i)
        children.size.times { |k| facts = prepend(facts, children[children.size - 1 - k]) }
        facts
      end

      # ----------------------------------------------------------------------
      # The shapes of the nodes
      # ----------------------------------------------------------------------

      #: (usize i) -> bool
      def child?(i) = @tree.nodes[i].subtree_end > i + 1

      #: (usize i) -> usize
      def subtree_size(i) = @tree.nodes[i].subtree_end - i

      #: (usize i) -> Array[usize]
      def children_of(i)
        children = [] #: Array[usize]
        child = i + 1
        while child < @tree.nodes[i].subtree_end
          children << child
          child = @tree.nodes[child].subtree_end
        end
        children
      end

      #: (usize child, u32 min) -> bool
      def unrolled?(child, min)
        !@nullable.nullable?(child) && min.positive? && min * subtree_size(child) <= Builder::UNROLL_LIMIT
      end

      #: (usize child, u32 min, u32? max) -> u8
      def rest_kind(child, min, max)
        checks_empty = @nullable.nullable?(child)
        return UNCOUNTED if !checks_empty && min.zero? && max.nil?
        if min.zero? && !max.nil? && (max == 1 || (!checks_empty && max * subtree_size(child) <= Builder::UNROLL_LIMIT))
          return OPTIONALS
        end

        COUNTED
      end

      #: (usize i) -> Array[task]
      def alt_ways(i)
        return @alt_ways[i] unless @alt_ways[i].empty?

        children = children_of(i)
        ways = [] #: Array[task]
        k = 0 #: usize
        while k < children.size
          set = @rewrites.one_char_set(children[k])
          run_end = k + 1
          union = [] #: Array[C::range]
          unless set.nil?
            set.each { union << it }
            while run_end < children.size
              next_set = @rewrites.one_char_set(children[run_end])
              break if next_set.nil?

              next_set.each { union << it }
              run_end += 1
            end
          end
          ways << (run_end == k + 1 ? Build.new(children[k]) : ReadSet.new(CodeRanges.normalize(union)))
          k = run_end
        end
        @alt_ways[i] = ways
        ways
      end

      #: (usize i, Array[C::range] ranges, Array[Array[u32]] sequences, bool shorter_first, bool forward) -> Array[task]
      def sequence_ways(i, ranges, sequences, shorter_first, forward)
        nonempty = [] #: Array[Array[u32]]
        sequences.each { nonempty << it unless it.empty? }
        others = [] #: Array[task]
        if @tree.nodes[i].ignore_case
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
      #: (usize x) -> usize?
      def lone_set(x)
        return nil unless @ops[x] == 1 && @terms[x] == PURE

        nodes = @tree.nodes
        i = x
        loop do
          node = nodes[i]
          case node.type
          when C::NODE_TYPE_GROUP then i += 1
          when C::NODE_TYPE_CONCAT
            children_of(i).each { |child| i = child if @ops[child] == 1 }
          when C::NODE_TYPE_QUANTIFIER
            return nil unless nodes[@reduced[i]].quantifier_type != C::QUANTIFIER_TYPE_POSSESSIVE

            i = @reduced[i] + 1
          when C::NODE_TYPE_ALT
            ways = alt_ways(i)
            way = ways[0]
            case way
            when ReadSet then return @ir.set(way.ranges)
            when Build then i = way.node
            else return nil
            end
          when C::NODE_TYPE_LITERAL, C::NODE_TYPE_CHAR_NAME
            bytes = node.type == C::NODE_TYPE_LITERAL ? node.buf : @strings[i]
            if node.ignore_case
              part = @literal_parts[i][0]
              return nil if @reads.folded_from_others?(part.first, i)

              bytes = @reads.encode_all(part)
            end
            char = C.scheme_next(C.encoding_t(@enc)[:scheme], bytes)
            return nil unless char[:status] == C::CHAR_VALID && char[:len] == bytes.bytesize

            return @ir.set([char[:code]..char[:code]])
          when C::NODE_TYPE_CHAR_TYPE then return @ir.set(@ranges[i])
          when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
            return @sequences[i].empty? ? @ir.set(@ranges[i]) : nil
          when C::NODE_TYPE_DOT
            return @ir.set([0..CodeRanges::MAX_CODE]) if node.allows_newline

            return @ir.set([0..(Lowering::NEWLINE - 1), (Lowering::NEWLINE + 1)..CodeRanges::MAX_CODE])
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
        after = @frame_firsts[nxt]
        sure_after = @frame_sures[nxt]
        first = 0 #: FirstBytes::byte_set
        sure = false
        case task
        when Build
          first = @own[task.node] | (after & @pass[task.node])
          sure = @sure[task.node] && sure_after
        when ReadSet then first = @bits.set(task.ranges)
        when ReadStr then first = @bits.str(task.bytes)
        when ReadNothing
          first = after
          sure = sure_after
        when ReadFolded then first = @bits.set(task.ranges)
        when ReadTrie then first = @bits.str(task.bytes)
        when EndCapture
          first = after
          sure = sure_after
        when EndAtomic, EndLook
          first = FirstBytes::ANYTHING
          sure = sure_after
        when EndNegLook then first = FirstBytes::ANYTHING
        when Goto
          first = @point_firsts[task.point]
          sure = @point_sures[task.point]
        when RepeatEnd then first = @point_firsts[task.head]
        when Optional then first = optional_first(task.child, task.exit, task.left)
        when RepeatRest
          facts = rest_facts(task.node + 1, task.min, task.max, task.unrolled)
          first = facts.own | (after & facts.pass)
          sure = facts.sure && sure_after
        when Match
          first = FirstBytes::ANYTHING
          sure = true
        end
        @frame_tasks << task
        @frame_nexts << nxt
        @frame_firsts << first
        @frame_sures << sure
        @frame_forwards << forward
        @frame_backs << back
        @frame_term_backs << PURE
        @frame_tasks.size - 1
      end

      #: (usize child, usize exit, u32 left) -> FirstBytes::byte_set
      def optional_first(child, exit, left)
        value = @point_firsts[exit]
        left.times { value = @own[child] | (value & @pass[child]) | @point_firsts[exit] }
        value
      end

      #: (usize frame, bool place) -> usize
      def new_point(frame, place)
        point = @point_frames.size
        @point_frames << frame
        @point_firsts << @frame_firsts[frame]
        @point_sures << @frame_sures[frame]
        @point_places << place
        @point_placed << false
        @point_starts << 0
        @point_throughs << point
        @point_heads << false
        @point_loops << 0
        point
      end

      #: (FirstBytes::byte_set first, bool place, usize loop) -> usize
      def new_head(first, place, loop)
        point = new_point(MATCH_FRAME, place)
        @point_firsts[point] = first
        @point_sures[point] = false
        @point_heads[point] = true
        @point_loops[point] = loop
        point
      end

      #: (usize point) -> void
      def place(point)
        @point_placed[point] = true
        @point_starts[point] = @num_units
        @current = point
        @ops_in_block = 0
        @memo_insn = nil
        return unless @point_places[point]

        @num_places += 1
        return if @point_heads[point]

        @memo_insn = @insns.size
        emit(:memo, Lowering::NO_MEMO, 0, 0)
      end

      #: (usize point) -> usize
      def enter(point)
        place(point)
        @point_frames[point]
      end

      #: (usize point) -> usize
      def through(point)
        found = point
        found = @point_throughs[found] while @point_throughs[found] != found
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
          known = @frame_term_backs[current]
          unless known == PURE
            found = known == BACKWARD
            break
          end

          path << current
          task = @frame_tasks[current]
          back = @frame_backs[current]
          ends = true
          case task
          when Build
            term = @terms[task.node]
            ends = term != PURE
            back = back || term == BACKWARD
          when EndCapture, EndAtomic, EndLook, ReadSet, ReadStr, ReadNothing, ReadFolded then ends = false
          when RepeatRest
            max = task.max
            ends = !(task.unrolled && !max.nil? && max.zero?)
          end
          if ends
            found = back
            break
          end
          current = @frame_nexts[current]
        end
        path.each { @frame_term_backs[it] = found ? BACKWARD : TERMINATED }
        found
      end

      # ----------------------------------------------------------------------
      # Instructions
      # ----------------------------------------------------------------------

      #: (Lowering::opcode op, u32 a, u32 b, u32 c) -> void
      def emit(op, a, b, c)
        @insns << [op, a, b, c]
        @num_units += Lowering.units(op)
      end

      #: (Lowering::opcode op, u32 a, u32 b, u32 c) -> void
      def emit_op(op, a, b, c)
        flush_strs
        emit(op, a, b, c)
        @ops_in_block += 1
      end

      #: () -> void
      def flush_strs
        return if @strs.empty?

        str = @strs[0]
        if @strs.size > 1
          bytes = [] #: Array[u8]
          @strs.each do |s|
            part = @ir.strs[s]
            part.bytesize.times { bytes << part.getbyte(it) }
          end
          str = @ir.str(bytes.pack('C*'))
        end
        @strs.clear
        emit(:str, str, 0, 0)
      end

      #: (usize operand, label target) -> void
      def label_operand(operand, target) = @fixups << [@insns.size - 1, operand, target]

      #: (usize at, usize operand, usize pc) -> void
      def fix(at, operand, pc)
        case operand
        when 1 then @insns[at][1] = pc
        when 2 then @insns[at][2] = pc
        else @insns[at][3] = pc
        end
      end

      #: (label target) -> usize
      def start_of(target)
        kind, index = target
        case kind
        when :through then @point_starts[through(index)]
        when :start then @point_starts[index]
        else @stub_starts[index]
        end
      end

      #: (usize point) -> void
      def jump(point)
        emit(:jump, 0, 0, 0)
        label_operand(1, [:through, point])
      end

      #: (String bytes, bool forward) -> void
      def read_str(bytes, forward)
        str = @ir.str(bytes)
        @ops_in_block += 1
        if forward
          @strs << str
        else
          flush_strs
          emit(:str_back, str, 0, 0)
        end
      end

      #: (Array[C::range] ranges, bool forward) -> void
      def read_set(ranges, forward)
        set = @ir.set(ranges)
        emit_op(forward ? :set : :set_back, set, 0, 0)
      end

      #: (Array[u32] codes, usize i, bool forward) -> void
      def read_fold_str(codes, i, forward)
        fold_str = @ir.fold_str(codes)
        node = @tree.nodes[i]
        fold = @ir.fold([node.charset_mode, node.case_fold[:kind], node.case_fold[:locale]])
        emit_op(forward ? :str_fold : :str_fold_back, fold_str, fold, 0)
      end

      # ----------------------------------------------------------------------
      # Steps
      # ----------------------------------------------------------------------

      # The frame where the block goes on, or `nil` where it ends.
      #
      #: (usize frame) -> usize?
      def step(frame)
        task = @frame_tasks[frame]
        nxt = @frame_nexts[frame]
        forward = @frame_forwards[frame]
        back = @frame_backs[frame]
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
          emit_op(forward ? :capture_end : :capture_end_back, task.group, 0, 0)
          nxt
        when EndAtomic
          emit_op(:atomic_end, task.atomic, 0, 0)
          nxt
        when EndLook
          emit_op(:look_end, task.look, 0, 0)
          nxt
        when EndNegLook
          flush_strs
          emit(:neg_look_end, task.look, 0, 0)
          nil
        when Goto then goto(task.point)
        when RepeatEnd then repeat_end(task.repeat, task.head)
        when Optional
          optional(task.child, task.exit, task.greedy, task.left, forward, back)
        when RepeatRest
          repeat_rest(task.node, task.min, task.max, task.greedy, task.unrolled, nxt, forward, back)
        else
          flush_strs
          emit(:match, 0, 0, 0)
          nil
        end
      end

      #: (usize i, usize nxt, bool forward, bool back) -> usize?
      def build(i, nxt, forward, back)
        node = @tree.nodes[i]
        case node.type
        when C::NODE_TYPE_LITERAL
          build_literal(i, node.buf, forward)
          nxt
        when C::NODE_TYPE_CHAR_NAME
          build_literal(i, @strings[i], forward)
          nxt
        when C::NODE_TYPE_CHAR_TYPE
          read_set(@ranges[i], forward)
          nxt
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
          return push_ways(sequence_ways(i, @ranges[i], @sequences[i], true, forward), nxt, forward, back) unless @sequences[i].empty?

          read_set(@ranges[i], forward)
          nxt
        when C::NODE_TYPE_DOT
          if node.allows_newline
            emit_op(forward ? :any : :any_back, 0, 0, 0)
          else
            emit_op(forward ? :any_but_newline : :any_but_newline_back, 0, 0, 0)
          end
          nxt
        when C::NODE_TYPE_GRAPHEME_CLUSTER
          emit_op(forward ? :grapheme_cluster : :grapheme_cluster_back, node.charset_mode, 0, 0)
          nxt
        when C::NODE_TYPE_NEWLINE
          after = begin_atomic(nxt, forward, back)
          push_ways([ReadStr.new(@reads.crlf), ReadSet.new(@reads.newlines)], after, forward, back)
        when C::NODE_TYPE_ASSERTION then build_assertion(i, nxt, back)
        when C::NODE_TYPE_QUANTIFIER then build_quantifier(i, nxt, forward, back)
        when C::NODE_TYPE_CAPTURE then build_capture(i, nxt, forward, back)
        when C::NODE_TYPE_GROUP then child?(i) ? new_frame(Build.new(i + 1), nxt, forward, back) : nxt
        when C::NODE_TYPE_ATOMIC
          after = begin_atomic(nxt, forward, back)
          child?(i) ? new_frame(Build.new(i + 1), after, forward, back) : after
        when C::NODE_TYPE_BACK_REF
          build_back_ref(i, forward)
          nxt
        when C::NODE_TYPE_CALL then build_capture(@tree.groups[node.capture_num], nxt, forward, back)
        when C::NODE_TYPE_KEEP
          emit_op(:keep, 0, 0, 0)
          nxt
        when C::NODE_TYPE_CONCAT
          children = children_of(i)
          frame = nxt
          children.size.times do |k|
            frame = new_frame(Build.new(children[forward ? children.size - 1 - k : k]), frame, forward, back)
          end
          frame
        else push_ways(alt_ways(i), nxt, forward, back)
        end
      end

      #: (usize i, String buf, bool forward) -> void
      def build_literal(i, buf, forward)
        unless @tree.nodes[i].ignore_case
          read_str(buf, forward)
          return
        end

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
        emit_op(:atomic_begin, atomic, 0, 0)
        new_frame(EndAtomic.new(atomic), nxt, forward, back)
      end

      #: (usize i, usize nxt, bool forward, bool back) -> usize
      def build_capture(i, nxt, forward, back)
        num = @tree.nodes[i].capture_num
        after = nxt
        if num.positive?
          emit_op(:capture_begin, num, 0, 0)
          after = new_frame(EndCapture.new(num), nxt, forward, back)
        end
        child?(i) ? new_frame(Build.new(i + 1), after, forward, back) : after
      end

      #: (usize i, bool forward) -> void
      def build_back_ref(i, forward)
        node = @tree.nodes[i]
        groups = @ir.group_list(TreeReads.descending(node.capture_nums))
        if node.ignore_case
          fold = @ir.fold([node.charset_mode, node.case_fold[:kind], node.case_fold[:locale]])
          emit_op(forward ? :back_ref_fold : :back_ref_fold_back, groups, fold, 0)
        else
          emit_op(forward ? :back_ref : :back_ref_back, groups, 0, 0)
        end
      end

      #: (usize i, usize nxt, bool back) -> usize?
      def build_assertion(i, nxt, back)
        node = @tree.nodes[i]
        case node.assertion_type
        when C::ASSERTION_TYPE_BEGIN_OF_LINE then emit_op(:begin_line, 0, 0, 0)
        when C::ASSERTION_TYPE_END_OF_LINE then emit_op(:end_line, 0, 0, 0)
        when C::ASSERTION_TYPE_BEGIN_OF_STRING then emit_op(:begin_string, 0, 0, 0)
        when C::ASSERTION_TYPE_END_OF_STRING_STRICT then emit_op(:end_string, 0, 0, 0)
        when C::ASSERTION_TYPE_END_OF_STRING_LOOSE then emit_op(:end_string_loose, 0, 0, 0)
        when C::ASSERTION_TYPE_BEGIN_OF_MATCHING then emit_op(:begin_matching, 0, 0, 0)
        when C::ASSERTION_TYPE_WORD_BOUNDARY, C::ASSERTION_TYPE_NON_WORD_BOUNDARY
          word = @ir.set(@char_sets.word(node.charset_mode, node.is_ascii_only))
          emit_op(node.assertion_type == C::ASSERTION_TYPE_WORD_BOUNDARY ? :word_boundary : :not_word_boundary, word, 0, 0)
        when C::ASSERTION_TYPE_GRAPHEME_BOUNDARY then emit_op(:grapheme_boundary, node.charset_mode, 0, 0)
        when C::ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY then emit_op(:not_grapheme_boundary, node.charset_mode, 0, 0)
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
      #: (usize i, bool look_forward, bool positive, usize nxt, bool back) -> usize?
      def build_lookaround(i, look_forward, positive, nxt, back)
        peek = @peeks[i]
        unless peek.nil?
          table = @ir.str(peek)
          @ops_in_block += 1
          unless !terminator_back?(nxt) && FirstByteSets.table_bits(peek).allbits?(@frame_firsts[nxt])
            flush_strs
            emit(:peek, table, 0, 0)
          end
          return nxt
        end

        look = @ir.new_look(positive, false, !look_forward)
        inner_back = back || !look_forward
        if positive
          emit_op(:look_begin, look, 0, 0)
          after = new_frame(EndLook.new(look), nxt, look_forward, inner_back)
          return child?(i) ? new_frame(Build.new(i + 1), after, look_forward, inner_back) : after
        end

        end_frame = new_frame(EndNegLook.new(look), MATCH_FRAME, look_forward, inner_back)
        body_frame = child?(i) ? new_frame(Build.new(i + 1), end_frame, look_forward, inner_back) : end_frame
        body = new_point(body_frame, false)
        after = new_point(nxt, false)
        flush_strs
        emit(:neg_look_begin, look, 0, 0)
        label_operand(2, [:start, after])
        @pending << after
        enter(body)
      end

      # ----------------------------------------------------------------------
      # Branches
      # ----------------------------------------------------------------------

      #: (Array[task] ways, usize nxt, bool forward, bool back) -> usize?
      def push_ways(ways, nxt, forward, back)
        return new_frame(ways[0], nxt, forward, back) if ways.size == 1
        if ways.empty?
          flush_strs
          emit(:fail, 0, 0, 0)
          return nil
        end

        join = new_point(nxt, !@frame_sures[nxt])
        to_join = new_frame(Goto.new(join), MATCH_FRAME, forward, back)
        entries = ways.map { new_point(new_frame(it, to_join, forward, back), false) }
        split(entries, back)
      end

      #: (usize trie, String bytes, bool shorter_first, usize nxt, bool forward, bool back) -> usize?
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
      #: (Array[usize] targets, bool back) -> usize?
      def split(targets, back)
        flush_strs
        rest = [] #: Array[FirstBytes::byte_set]
        unless back
          rest = Array.new(targets.size + 1, 0)
          k = targets.size
          while k.positive?
            k -= 1
            rest[k] = rest[k + 1] | @point_firsts[targets[k]]
          end
        end
        k = targets.size
        while k > 1
          k -= 1
          @pending << targets[k]
        end
        first = targets[0]
        return loop_peek(targets, rest) if targets.size == 2 && @point_placed[first] && !@point_placed[targets[1]] &&
                                           memo_only?

        choose(targets, 0, rest)
        if @point_placed[first]
          jump(first)
          return nil
        end

        enter(first)
      end

      # Whether the block has nothing but its MEMO yet.
      #
      #: () -> bool
      def memo_only?
        memo = @memo_insn
        !memo.nil? && memo + 1 == @insns.size
      end

      # A memo location whose block has nothing but a choice of a block before
      # and the next one is a LOOP_PEEK.
      #
      #: (Array[usize] targets, Array[FirstBytes::byte_set] rest) -> usize
      def loop_peek(targets, rest)
        @insns.pop
        @num_units -= 1
        @memo_insn = nil
        table = nil #: usize?
        table = Lowering.peek_table_in(@ir, @peek_tables, @point_firsts[targets[0]], rest[1]) unless rest.empty?
        emit(:loop_peek, Lowering.peek_str_in(@ir, table), 0, Lowering::NO_MEMO)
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
        table = nil #: usize?
        table = Lowering.peek_table_in(@ir, @peek_tables, @point_firsts[targets[from]], rest[from + 1]) unless rest.empty?
        if table.nil?
          emit(:push, 0, 0, 0)
          label_operand(1, target)
        else
          emit(:split_peek, table, 0, 0)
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
          emit(:jump, 0, 0, 0)
          label_operand(1, [:start, targets[from]])
          i += 1
        end
      end

      # The block ends with a jump to `point`; an empty block is the same as
      # `point`, and so is its memo location.
      #
      #: (usize point) -> usize?
      def goto(point)
        flush_strs
        if @ops_in_block.zero?
          @point_throughs[@current] = point
          unless @memo_insn.nil?
            @insns.pop
            @num_units -= 1
            @num_places -= 1
            @memo_insn = nil
            @point_places[point] = true unless @point_placed[point]
          end
        end
        if @point_placed[point]
          jump(point)
          return nil
        end
        return enter(point) unless @point_heads[point]

        head = @loops[@point_loops[point]]
        repeat = head.repeat
        return enter_repeat_head(point, head, repeat) unless repeat.nil?

        char_set = head.char_set
        return enter_char_loop(point, head, char_set) unless char_set.nil?
        return enter_loop_head(point, head) if head.waiting

        @loops[@point_loops[point]].waiting = true
        jump(point)
        enter(head.body)
      end

      # ----------------------------------------------------------------------
      # Repetitions
      # ----------------------------------------------------------------------

      #: (usize i, usize nxt, bool forward, bool back) -> usize?
      def build_quantifier(i, nxt, forward, back)
        index = @reduced[i]
        min = @reduced_mins[i]
        node = @tree.nodes[index]
        max = node.upper_bound
        greedy = node.quantifier_type != C::QUANTIFIER_TYPE_RELUCTANT
        after = nxt
        after = begin_atomic(nxt, forward, back) if node.quantifier_type == C::QUANTIFIER_TYPE_POSSESSIVE
        child = index + 1
        return repeat_rest(index, min, max, greedy, false, after, forward, back) unless unrolled?(child, min)

        frame = new_frame(RepeatRest.new(index, 0, max.nil? ? nil : max - min, greedy, true), after, forward, back)
        min.times { frame = new_frame(Build.new(child), frame, forward, back) }
        frame
      end

      #: (usize node, u32 min, u32? max, bool greedy, bool unrolled, usize nxt, bool forward, bool back) -> usize?
      def repeat_rest(node, min, max, greedy, unrolled, nxt, forward, back)
        return nxt if unrolled && !max.nil? && max.zero?

        child = node + 1
        case rest_kind(child, min, max)
        when UNCOUNTED then uncounted_loop(child, greedy, nxt, forward, back)
        when OPTIONALS
          count = 0 #: u32
          count = max unless max.nil?
          exit_point = new_point(nxt, count.positive? && !@frame_sures[nxt])
          return goto(exit_point) if count.zero?

          optional(child, exit_point, greedy, count, forward, back)
        else counted_repeat(child, min, max, greedy, nxt, forward, back)
        end
      end

      #: (usize child, usize exit_point, bool greedy, u32 left, bool forward, bool back) -> usize?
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

      #: (usize child, bool greedy, usize nxt, bool forward, bool back) -> usize?
      def uncounted_loop(child, greedy, nxt, forward, back)
        exit_point = new_point(nxt, false)
        char_set = greedy && !back ? lone_set(child) : nil
        index = @loops.size
        @loops << Loop.new(0, exit_point, greedy, nil, char_set, back, false)
        head = new_head(@own[child] | @point_firsts[exit_point], true, index)
        body_frame = new_frame(Build.new(child), new_frame(Goto.new(head), MATCH_FRAME, forward, back), forward, back)
        @loops[index].body = new_point(body_frame, false)
        goto(head)
      end

      #: (usize child, u32 min, u32? max, bool greedy, usize nxt, bool forward, bool back) -> usize?
      def counted_repeat(child, min, max, greedy, nxt, forward, back)
        checks_empty = @nullable.nullable?(child)
        repeat = @ir.new_repeat(min, max, checks_empty, false)
        @repeat_exit_points << 0
        emit_op(:repeat_init, repeat, 0, 0) if checks_empty || !min.zero? || !max.nil?
        incoming = 1 #: usize
        incoming += 1 if !max.nil? && max > min
        incoming += 1 if checks_empty
        exit_point = new_point(nxt, incoming >= 2 && !@frame_sures[nxt])
        index = @loops.size
        @loops << Loop.new(0, exit_point, greedy, repeat, nil, back, false)
        fixed = !max.nil? && max == min
        head = new_head(@own[child] | @point_firsts[exit_point], !fixed, index)
        body_frame = new_frame(Build.new(child), new_frame(RepeatEnd.new(repeat, head), MATCH_FRAME, forward, back),
                               forward, back)
        @loops[index].body = new_point(body_frame, false)
        goto(head)
      end

      #: (usize head, Loop loop, usize char_set) -> usize
      def enter_char_loop(head, loop, char_set)
        place(head)
        table = Lowering.peek_table_in(@ir, @peek_tables, @point_firsts[loop.body], @point_firsts[loop.exit])
        emit(:loop_set, char_set, Lowering.peek_str_in(@ir, table), Lowering::NO_MEMO)
        enter(loop.exit)
      end

      # The head of a loop that counts nothing is after its body.
      #
      #: (usize head, Loop loop) -> usize
      def enter_loop_head(head, loop)
        place(head)
        body_first = @point_firsts[loop.body]
        exit_first = @point_firsts[loop.exit]
        if loop.greedy
          table = nil #: usize?
          table = Lowering.peek_table_in(@ir, @peek_tables, body_first, exit_first) unless loop.backward
          emit(:loop_peek, Lowering.peek_str_in(@ir, table), 0, Lowering::NO_MEMO)
          label_operand(2, [:through, loop.body])
        else
          emit(:memo, Lowering::NO_MEMO, 0, 0)
          rest = [] #: Array[FirstBytes::byte_set]
          rest = [exit_first | body_first, body_first, 0] unless loop.backward
          choose([loop.exit, loop.body], 0, rest)
        end
        enter(loop.exit)
      end

      #: (usize head, Loop loop, usize repeat) -> usize
      def enter_repeat_head(head, loop, repeat)
        place(head)
        emit(loop.greedy ? :repeat_greedy : :repeat_lazy, repeat, Lowering::NO_MEMO, 0)
        @repeat_exit_points[repeat] = loop.exit
        emit(:loop_enter, repeat, 0, 0)
        @pending << loop.exit
        enter(loop.body)
      end

      #: (usize repeat, usize head) -> usize?
      def repeat_end(repeat, head)
        flush_strs
        emit(:repeat_end, repeat, 0, 0)
        label_operand(2, [:start, head])
        exit_point = @loops[@point_loops[head]].exit
        return nil if @point_placed[exit_point]

        enter(exit_point)
      end
    end
  end
end
