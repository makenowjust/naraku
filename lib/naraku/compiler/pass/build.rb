# frozen_string_literal: true

module Naraku
  class Compiler
    # Makes the IR of a tree for an encoding, by the tasks on a stack so that
    # the depth of the tree takes no depth of calls.
    # @nodoc
    class Builder # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   # @kikyo fields: group dir
      #   type subroutine = [u32, direction]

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

      BeginBranch = Data.define(
        :entries #: Array[usize]
      )

      EndChoice = Data.define(
        :block, #: usize
        :entries, #: Array[usize]
        :join #: usize
      )

      AddOp = Data.define(
        :op #: IR::op
      )

      Terminate = Data.define(
        :term #: IR::term
      )

      TerminateAt = Data.define(
        :block, #: usize
        :term #: IR::term
      )

      GoOn = Data.define(
        :block #: usize
      )

      LeaveRegion = Data.define(
        :parent #: u32?
      )

      RestoreDir = Data.define(
        :dir #: direction
      )

      RepeatRest = Data.define(
        :node, #: usize
        :min, #: u32
        :max, #: u32?
        :greedy, #: bool
        :unrolled #: bool
      )

      OptionalIteration = Data.define(
        :exit, #: usize
        :greedy #: bool
      )

      AfterAbsence = Data.define(
        :shortest_match, #: usize
        :after #: usize
      )

      # @rbs!
      #   type task = Build | ReadSet | ReadStr | ReadNothing | ReadFolded | ReadTrie | BeginBranch | EndChoice | AddOp
      #             | Terminate | TerminateAt | GoOn | LeaveRegion | RestoreDir | RepeatRest | OptionalIteration
      #             | AfterAbsence

      # A group this small in a subroutine is read in place, not called, as a
      # call takes a frame on the stack.
      MAX_NESTED_GROUP_NODES = 16 #: usize

      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @exprs: Array[Runtime::flat_class_expr_t]
      # @rbs @groups: Array[usize]
      # @rbs @enc: C::Encoding
      # @rbs @optimize: bool
      # @rbs @names: Names
      # @rbs @folds: CaseFolds
      # @rbs @char_sets: CharSets
      # @rbs @nullable: Nullable
      # @rbs @rewrites: TreeRewrites
      # @rbs @inlined: Array[bool]
      # @rbs @called: Array[bool]
      # @rbs @in_subroutine: bool
      # @rbs @class_set_singles: Array[Array[C::code_range]]
      # @rbs @class_set_sequences: Array[Array[Array[u32]]]
      # @rbs @ir: IR
      # @rbs @region: u32?
      # @rbs @dir: direction
      # @rbs @block: usize
      # @rbs @tasks: Array[task]
      # @rbs @subroutines: Array[subroutine]
      # @rbs @subroutine_entries: Array[usize]
      # @rbs @subroutine_indices: Hash[subroutine, usize]
      # @rbs @reads: TreeReads

      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Array[usize] groups, C::Encoding enc,
      #   bool optimize, Names names, CaseFolds folds, CharSets char_sets, Nullable nullable, TreeRewrites rewrites,
      #   Array[bool] inlined, usize pattern_length) -> void
      def initialize(nodes, exprs, groups, enc, optimize, names, folds, char_sets, nullable, rewrites, inlined, pattern_length) # rubocop:disable Metrics/ParameterLists
        @nodes = nodes
        @exprs = exprs
        @groups = groups
        @enc = enc
        @optimize = optimize
        @names = names
        @folds = folds
        @char_sets = char_sets
        @nullable = nullable
        @rewrites = rewrites
        @inlined = inlined
        @called = Array.new(groups.size, false)
        @in_subroutine = false
        @class_set_singles = Array.new(nodes.size, [])
        @class_set_sequences = Array.new(nodes.size, [])
        @ir = IR.new(pattern_length)
        @region = nil
        @dir = :forward
        @block = 0
        @tasks = []
        @subroutines = []
        @subroutine_entries = []
        @subroutine_indices = {}
        @reads = TreeReads.new(nodes, exprs, enc, names, folds)
      end

      # The pattern has passed `PatternChecks`.
      #
      #: (u32 num_captures) -> IR
      def build_pattern(num_captures)
        find_called_groups
        collect_class_sets
        @ir.num_captures = num_captures
        entry = @ir.new_block
        enter_region(IR::PatternRegion.new, entry)
        @block = entry
        @tasks << Build.new(0)
        run
        @ir.terminate(@block, IR::Match.new)
        build_subroutines
        @char_sets.builtins.each { |key, ranges| @ir.note_builtin(ranges, key) }
        @ir
      end

      private

      #: (u32 num) -> usize
      def call_target(num) = num.zero? ? 0 : @groups[num]

      # None when the groups are read at a level, as a call of a nested group
      # would read it one depth deeper.
      #
      #: () -> void
      def find_called_groups
        return if FlatNodes.reads_levels?(@nodes)

        @nodes.each_with_index { |node, i| @called[node[:capture_num]] = true if node[:type] == C::NODE_TYPE_CALL && !@inlined[i] }
      end

      #: () -> void
      def collect_class_sets
        @nodes.each_with_index do |node, i|
          type = node[:type]
          next unless node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_CLASS_SETS) && (type == C::NODE_TYPE_CHAR_CLASS || type == C::NODE_TYPE_CHAR_PROP) # rubocop:disable Style/MultipleComparison

          set = ClassSet.of_node(@nodes, @exprs, i, @names, @char_sets, @folds)
          @class_set_singles[i] = set.singles
          @class_set_sequences[i] = set.sequences
        end
      end

      #: () -> void
      def run
        step(@tasks.pop) until @tasks.empty?
        @tasks.clear
      end

      #: (task task) -> void
      def step(task)
        case task
        when Build then build(task.node)
        when ReadSet then read_set(task.ranges)
        when ReadStr then read_str(task.bytes)
        when ReadNothing
          # The empty string is read where the matching is.
        when ReadFolded
          read_set(task.ranges)
          read_fold_str(task.rest, task.node)
        when ReadTrie then read_trie(task.trie, task.bytes, task.shorter_first)
        when BeginBranch
          @block = @ir.new_block
          task.entries << @block
        when EndChoice
          @ir.terminate(task.block, IR::Split.new(task.entries))
          @block = task.join
        when AddOp then @ir.add_op(@block, task.op)
        when Terminate then @ir.terminate(@block, task.term)
        when TerminateAt then @ir.terminate(task.block, task.term)
        when GoOn then @block = task.block
        when LeaveRegion then leave_region(task.parent)
        when RestoreDir then @dir = task.dir
        when RepeatRest then repeat_rest(task.node, task.min, task.max, task.greedy, task.unrolled)
        when OptionalIteration
          body = @ir.new_block
          @ir.terminate(@block, IR::Split.new(task.greedy ? [body, task.exit] : [task.exit, body]))
          @block = body
        when AfterAbsence then absence_ranges(task.shortest_match, task.after)
        end
      end

      #: (usize i) -> void
      def build(i)
        return if @optimize && @rewrites.dropped?(i)

        node = @nodes[i]
        case node[:type]
        when C::NODE_TYPE_LITERAL then build_literal(i, node[:buf])
        when C::NODE_TYPE_CHAR_NAME then build_literal(i, @reads.char_name_bytes(i))
        when C::NODE_TYPE_CHAR_TYPE then read_set(@char_sets.of_node(i))
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS then build_char_set(i)
        when C::NODE_TYPE_DOT
          if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE)
            read_any(@block)
          else
            add_read(@block, IR::AnyButNewline.new, IR::AnyButNewlineBack.new)
          end
        when C::NODE_TYPE_GRAPHEME_CLUSTER
          mode = mode_of(i)
          add_read(@block, IR::GraphemeCluster.new(mode), IR::GraphemeClusterBack.new(mode))
        when C::NODE_TYPE_NEWLINE then build_newline
        when C::NODE_TYPE_ASSERTION then build_assertion(i)
        when C::NODE_TYPE_QUANTIFIER then build_quantifier(i)
        when C::NODE_TYPE_CAPTURE
          if nested_call?(i)
            call_subroutine(node[:capture_num])
          else
            build_capture(i)
          end
        when C::NODE_TYPE_GROUP then build_child(i)
        when C::NODE_TYPE_ATOMIC
          begin_atomic
          build_child(i)
        when C::NODE_TYPE_BACK_REF then build_back_ref(i)
        when C::NODE_TYPE_CALL then build_call(i)
        when C::NODE_TYPE_ABSENCE then build_absence(i)
        when C::NODE_TYPE_KEEP then @ir.add_op(@block, IR::Keep.new)
        when C::NODE_TYPE_CONDITIONAL then build_conditional(i)
        when C::NODE_TYPE_CONCAT then build_concat(i)
        when C::NODE_TYPE_ALT then build_alt(i)
        else raise NotImplementedError, "node #{node[:type]}"
        end
      end

      #: (usize i) -> void
      def build_child(i)
        @tasks << Build.new(i + 1) if child?(i)
      end

      #: (usize i) -> bool
      def child?(i) = @nodes[i][:subtree_end] > i + 1

      #: (usize i) -> Array[usize]
      def children_of(i)
        count = 0 #: usize
        child = i + 1
        while child < @nodes[i][:subtree_end]
          count += 1
          child = @nodes[child][:subtree_end]
        end
        child = i + 1
        Array.new(count) do
          at = child
          child = @nodes[child][:subtree_end]
          at
        end
      end

      # ----------------------------------------------------------------------
      # Characters
      # ----------------------------------------------------------------------

      #: (usize i, String buf) -> void
      def build_literal(i, buf)
        unless @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          read_str(buf)
          return
        end

        parts = @reads.literal_parts(i, buf)
        parts.size.times do |k|
          part = @dir == :forward ? parts[k] : parts[parts.size - 1 - k]
          if @reads.folded_from_others?(part.first, i)
            read_fold_str(part, i)
          else
            read_str(@reads.encode_all(part))
          end
        end
      end

      #: (usize i) -> usize
      def fold_of(i)
        node = @nodes[i]
        @ir.fold([node[:charset_mode], node[:case_fold][:kind], node[:case_fold][:locale]])
      end

      #: (usize i) -> C::charset_mode_t
      def mode_of(i) = @nodes[i][:charset_mode]

      #: (usize block, IR::op forward, IR::op backward) -> void
      def add_read(block, forward, backward)
        @ir.add_op(block, @dir == :forward ? forward : backward)
      end

      #: (String bytes) -> void
      def read_str(bytes)
        str = @ir.str(bytes)
        add_read(@block, IR::Str.new(str), IR::StrBack.new(str))
      end

      #: (Array[C::code_range] ranges) -> void
      def read_set(ranges)
        set = @ir.set(ranges)
        add_read(@block, IR::CharSet.new(set), IR::CharSetBack.new(set))
      end

      #: (usize block) -> void
      def read_any(block) = add_read(block, IR::Any.new, IR::AnyBack.new)

      #: (Array[u32] codes, usize i) -> void
      def read_fold_str(codes, i)
        fold_str = @ir.fold_str(codes)
        fold = fold_of(i)
        add_read(@block, IR::StrFold.new(fold_str, fold), IR::StrFoldBack.new(fold_str, fold))
      end

      # Without `(*class_sets)`, a set reads a character before its sequences,
      # the shorter first; under it, the longer first. Neither is atomic.
      #
      #: (usize i) -> void
      def build_char_set(i)
        node = @nodes[i]
        if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_CLASS_SETS)
          read_sequences(i, @class_set_singles[i], @class_set_sequences[i], false)
        elsif node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          ranges, sequences = @char_sets.ignore_case(i)
          read_sequences(i, ranges, sequences, true)
        else
          ranges = @char_sets.of_node(i)
          read_sequences(i, ranges, @char_sets.strings(i), true)
        end
      end

      #: (usize i, Array[C::code_range] ranges, Array[Array[u32]] sequences, bool shorter_first) -> void
      def read_sequences(i, ranges, sequences, shorter_first)
        if sequences.empty?
          read_set(ranges)
          return
        end

        nonempty = [] #: Array[Array[u32]]
        sequences.each { nonempty << it unless it.empty? }
        others = [] #: Array[task]
        if @nodes[i][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          nonempty.each { add_folded_ways(others, i, it) }
        else
          add_trie_ways(others, @reads.new_trie(nonempty, @dir == :forward), shorter_first)
        end
        ways = [] #: Array[task]
        others.each { ways << it } unless shorter_first
        ways << ReadSet.new(ranges) unless ranges.empty?
        ways << ReadNothing.new if nonempty.size < sequences.size
        others.each { ways << it } if shorter_first
        if ways.empty?
          read_set([])
        else
          push_ways(ways)
        end
      end

      #: (Array[task] ways, usize i, Array[u32] folded) -> void
      def add_folded_ways(ways, i, folded)
        forward = @dir == :forward
        @reads.folded_firsts(i, folded, forward).each_with_index do |chars, k|
          rest = @reads.folded_rest(folded, k + 1, forward)
          ways << ReadFolded.new(CodeRanges.normalize(chars.map { it..it }), rest, i) unless chars.empty?
        end
      end

      #: (Array[task] ways, usize node, bool shorter_first) -> void
      def add_trie_ways(ways, node, shorter_first)
        @reads.trie_ways(node, @dir == :forward).each { |child, bytes| ways << ReadTrie.new(child, bytes, shorter_first) }
      end

      #: (usize trie, String bytes, bool shorter_first) -> void
      def read_trie(trie, bytes, shorter_first)
        read_str(bytes)
        ways = [] #: Array[task]
        terminal = @reads.trie_terminal?(trie)
        ways << ReadNothing.new if terminal && shorter_first
        add_trie_ways(ways, trie, shorter_first)
        ways << ReadNothing.new if terminal && !shorter_first
        push_ways(ways)
      end

      # `\R` is atomic: CR LF is not given back.
      #
      #: () -> void
      def build_newline
        begin_atomic
        push_ways([ReadStr.new(@reads.crlf), ReadSet.new(@reads.newlines)])
      end

      # ----------------------------------------------------------------------
      # Assertions
      # ----------------------------------------------------------------------

      #: (usize i) -> void
      def build_assertion(i)
        node = @nodes[i]
        case node[:assertion_type]
        when C::ASSERTION_TYPE_BEGIN_OF_LINE then @ir.add_op(@block, IR::Assert.new(:begin_line))
        when C::ASSERTION_TYPE_END_OF_LINE then @ir.add_op(@block, IR::Assert.new(:end_line))
        when C::ASSERTION_TYPE_BEGIN_OF_STRING then @ir.add_op(@block, IR::Assert.new(:begin_string))
        when C::ASSERTION_TYPE_END_OF_STRING_STRICT then @ir.add_op(@block, IR::Assert.new(:end_string))
        when C::ASSERTION_TYPE_END_OF_STRING_LOOSE then @ir.add_op(@block, IR::Assert.new(:end_string_loose))
        when C::ASSERTION_TYPE_END_OF_PREVIOUS_MATCH then @ir.add_op(@block, IR::Assert.new(:end_previous_match))
        when C::ASSERTION_TYPE_WORD_BOUNDARY, C::ASSERTION_TYPE_NON_WORD_BOUNDARY
          word = @ir.set(@char_sets.word(node[:charset_mode], node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IS_ASCII_ONLY)))
          op = node[:assertion_type] == C::ASSERTION_TYPE_WORD_BOUNDARY ? IR::WordBoundary.new(word) : IR::NotWordBoundary.new(word) #: IR::op
          @ir.add_op(@block, op)
        when C::ASSERTION_TYPE_GRAPHEME_BOUNDARY then @ir.add_op(@block, IR::GraphemeBoundary.new(mode_of(i)))
        when C::ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY then @ir.add_op(@block, IR::NotGraphemeBoundary.new(mode_of(i)))
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD then build_lookaround(i, :forward, true)
        when C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD then build_lookaround(i, :forward, false)
        when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND then build_lookaround(i, :backward, true)
        when C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND then build_lookaround(i, :backward, false)
        end
      end

      # A lookaround is atomic. A positive one keeps the captures made in it.
      #
      #: (usize i, direction dir, bool positive) -> void
      def build_lookaround(i, dir, positive)
        if @optimize
          table = @rewrites.byte_peek(i)
          unless table.nil?
            @ir.add_op(@block, IR::Peek.new(@ir.str(table)))
            return
          end
        end

        index = @ir.new_look(positive, child?(i) && FlatNodes.sets_groups?(@nodes, i + 1), dir == :backward)
        if positive
          @ir.add_op(@block, IR::LookBegin.new(index))
          parent = enter_region(IR::LookaroundRegion.new(index), @block)
          @tasks << AddOp.new(IR::LookEnd.new(index))
          @tasks << LeaveRegion.new(parent)
        else
          body = @ir.new_block
          after = @ir.new_block
          @ir.terminate(@block, IR::NegLook.new(index, body, after))
          parent = enter_region(IR::LookaroundRegion.new(index), @block)
          @block = body
          @tasks << GoOn.new(after)
          @tasks << LeaveRegion.new(parent)
          @tasks << Terminate.new(IR::NegLookEnd.new(index))
        end
        @tasks << RestoreDir.new(@dir)
        @dir = dir
        build_child(i)
      end

      # ----------------------------------------------------------------------
      # Structures
      # ----------------------------------------------------------------------

      #: (usize i) -> void
      def build_concat(i)
        children = children_of(i)
        children.size.times do |k|
          @tasks << Build.new(children[@dir == :forward ? children.size - 1 - k : k])
        end
      end

      # Adjacent branches that read one character each are one set: they set no
      # group, so the later ones fail where the first one failed.
      #
      #: (usize i) -> void
      def build_alt(i)
        children = children_of(i)
        ways = [] #: Array[task]
        k = 0 #: usize
        while k < children.size
          set = @optimize ? @rewrites.one_char_set(children[k]) : nil #: Array[C::code_range]?
          run_end = k + 1
          union = [] #: Array[C::code_range]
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
        push_ways(ways)
      end

      #: (Array[task] ways) -> void
      def push_ways(ways)
        if ways.size == 1
          @tasks << ways.first
          return
        end

        join = @ir.new_block
        entries = [] #: Array[usize]
        @tasks << EndChoice.new(@block, entries, join)
        ways.size.times do |k|
          @tasks << Terminate.new(IR::Goto.new(join))
          @tasks << ways[ways.size - 1 - k]
          @tasks << BeginBranch.new(entries)
        end
      end

      #: () -> void
      def begin_atomic
        index = @ir.new_atomic
        @ir.add_op(@block, IR::AtomicBegin.new(index))
        parent = enter_region(IR::AtomicRegion.new(index), @block)
        @tasks << AddOp.new(IR::AtomicEnd.new(index))
        @tasks << LeaveRegion.new(parent)
      end

      # `(?~X)` reads the ranges, from the longest, that end before the end of
      # the shortest match of `.*?X`, which fails after it records each end so
      # that the captures made in X do not stay.
      #
      #: (usize i) -> void
      def build_absence(i)
        index = @ir.new_shortest_match
        head = @ir.new_block
        after = @ir.new_block
        @ir.terminate(@block, IR::ShortestMatch.new(index, head, after))
        parent = enter_region(IR::ShortestMatchRegion.new(index), @block)
        x = @ir.new_block
        step = @ir.new_block
        @ir.shortest_match_contents << [x, @dir == :backward]
        @ir.add_op(head, IR::ShortestMatchFrom.new(index))
        @ir.terminate(head, IR::Split.new([x, step]))
        read_any(step)
        @ir.terminate(step, IR::Goto.new(head))
        @block = x
        @tasks << AfterAbsence.new(index, after)
        @tasks << LeaveRegion.new(parent)
        @tasks << Terminate.new(IR::ShortestMatchEnd.new(index))
        build_child(i)
      end

      #: (usize shortest_match, usize block) -> void
      def absence_ranges(shortest_match, block)
        @ir.add_op(block, IR::BeforeShortestMatch.new(shortest_match))
        head = @ir.new_block
        @ir.terminate(block, IR::Goto.new(head))
        body = @ir.new_block
        exit_block = @ir.new_block
        parent = enter_region(IR::LoopRegion.new(shortest_match), head)
        read_any(body)
        @ir.add_op(body, IR::BeforeShortestMatch.new(shortest_match))
        @ir.terminate(body, IR::Goto.new(head))
        leave_region(parent)
        @ir.terminate(head, IR::Split.new([body, exit_block]))
        @block = exit_block
      end

      #: (usize i) -> void
      def build_capture(i)
        num = @nodes[i][:capture_num]
        if num.positive?
          @ir.add_op(@block, IR::CaptureBegin.new(num))
          parent = enter_region(IR::CaptureRegion.new(num), @block)
          @tasks << AddOp.new(@dir == :forward ? IR::CaptureEnd.new(num) : IR::CaptureEndBack.new(num))
          @tasks << LeaveRegion.new(parent)
        end
        build_child(i)
      end

      # ----------------------------------------------------------------------
      # References
      # ----------------------------------------------------------------------

      # Reads the first group of the name, from the largest number, that is set
      # and matches, and does not come back to try the others.
      #
      #: (usize i) -> void
      def build_back_ref(i)
        node = @nodes[i]
        groups = @ir.group_list(TreeReads.descending(node[:capture_nums]))
        if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_DEPTH)
          level = level_of(i)
          if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
            fold = fold_of(i)
            add_read(@block, IR::BackRefLevelFold.new(groups, fold, level), IR::BackRefLevelFoldBack.new(groups, fold, level))
          else
            add_read(@block, IR::BackRefLevel.new(groups, level), IR::BackRefLevelBack.new(groups, level))
          end
        elsif node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          fold = fold_of(i)
          add_read(@block, IR::BackRefFold.new(groups, fold), IR::BackRefFoldBack.new(groups, fold))
        else
          add_read(@block, IR::BackRef.new(groups), IR::BackRefBack.new(groups))
        end
      end

      # In two's complement.
      #
      #: (usize i) -> u32
      def level_of(i)
        depth = @nodes[i][:depth]
        depth.negative? ? depth + 0x1_0000_0000 : depth
      end

      #: (usize i) -> void
      def build_conditional(i)
        node = @nodes[i]
        yes = @ir.new_block
        check = @block
        TreeReads.descending(node[:capture_nums]).each do |num|
          following = @ir.new_block
          test =
            if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_DEPTH)
              IR::IfSetLevel.new(num, level_of(i), yes, following)
            else
              IR::IfSet.new(num, yes, following)
            end #: IR::term
          @ir.terminate(check, test)
          check = following
        end
        join = @ir.new_block
        branches = children_of(i)
        @block = yes
        @tasks << GoOn.new(join)
        @tasks << Terminate.new(IR::Goto.new(join))
        @tasks << Build.new(branches[1]) if branches.size > 1
        @tasks << GoOn.new(check)
        @tasks << Terminate.new(IR::Goto.new(join))
        @tasks << Build.new(branches.first) unless branches.empty?
      end

      # A call reads the group one depth deeper.
      #
      #: (usize i) -> void
      def build_call(i)
        num = @nodes[i][:capture_num]
        if @inlined[i]
          build_capture(@groups[num])
          return
        end

        call_subroutine(num)
      end

      #: (usize i) -> bool
      def nested_call?(i)
        num = @nodes[i][:capture_num]
        @in_subroutine && num.positive? && @called[num] && subtree_size(i) > MAX_NESTED_GROUP_NODES
      end

      #: (u32 num) -> void
      def call_subroutine(num)
        key = [num, @dir] #: subroutine
        index = @subroutine_indices[key] ||= add_subroutine(key)
        after = @ir.new_block
        @ir.terminate(@block, IR::Call.new(@subroutine_entries[index], after))
        @block = after
      end

      #: (subroutine key) -> usize
      def add_subroutine(key)
        @subroutines << key
        @subroutine_entries << @ir.new_block
        @subroutines.size - 1
      end

      #: () -> void
      def build_subroutines
        @in_subroutine = true
        k = 0 #: usize
        while k < @subroutines.size
          num, dir = @subroutines[k]
          entry = @subroutine_entries[k]
          leave_region(nil)
          enter_region(IR::SubroutineRegion.new(num, dir == :backward), entry)
          @dir = dir
          @block = entry
          @tasks << Terminate.new(IR::Return.new)
          root = call_target(num)
          if @nodes[root][:type] == C::NODE_TYPE_CAPTURE
            build_capture(root)
          else
            @tasks << Build.new(root)
          end
          run
          @dir = :forward
          leave_region(nil)
          k += 1
        end
        @in_subroutine = false
      end

      # ----------------------------------------------------------------------
      # Repetitions
      # ----------------------------------------------------------------------

      # The mandatory iterations of small contents that cannot match the empty
      # string are unrolled, so that a position where the first fails takes
      # nothing more.
      #
      #: (usize i) -> void
      def build_quantifier(i)
        return if @optimize && @rewrites.vacant?(i)

        index = i
        min = @nodes[i][:lower_bound]
        index, min = @rewrites.reduce_nested(i) if @optimize
        node = @nodes[index]
        max = FlatNodes.upper_bound(node)
        greedy = node[:quantifier_type] != C::QUANTIFIER_TYPE_RELUCTANT
        begin_atomic if node[:quantifier_type] == C::QUANTIFIER_TYPE_POSSESSIVE
        child = index + 1
        if @optimize && @rewrites.unrolled?(child, min)
          @tasks << RepeatRest.new(index, 0, max.nil? ? nil : max - min, greedy, true)
          min.times { @tasks << Build.new(child) }
        else
          repeat_rest(index, min, max, greedy, false)
        end
      end

      #: (usize node, u32 min, u32? max, bool greedy, bool unrolled) -> void
      def repeat_rest(node, min, max, greedy, unrolled)
        return if unrolled && !max.nil? && max.zero?

        child = node + 1
        case @optimize ? @rewrites.rest_kind(child, min, max) : TreeRewrites::COUNTED
        when TreeRewrites::UNCOUNTED then uncounted_loop(child, greedy)
        when TreeRewrites::OPTIONALS then optionals(child, greedy, max.nil? ? 0 : max)
        else counted_repeat(child, min, max, greedy, @nullable.nullable?(child))
        end
      end

      #: (usize i) -> usize
      def subtree_size(i) = @nodes[i][:subtree_end] - i

      #: (usize child, u32 min, u32? max, bool greedy, bool checks_empty) -> void
      def counted_repeat(child, min, max, greedy, checks_empty)
        index = @ir.new_repeat(min, max, checks_empty, FlatNodes.sets_groups?(@nodes, child))
        @ir.add_op(@block, IR::RepeatInit.new(index)) if checks_empty || !min.zero? || !max.nil?
        head = @ir.new_block
        @ir.terminate(@block, IR::Goto.new(head))
        body = @ir.new_block
        exit_block = @ir.new_block
        parent = enter_region(IR::RepeatRegion.new(index), head)
        @block = body
        @tasks << GoOn.new(exit_block)
        @tasks << TerminateAt.new(head, IR::Repeat.new(index, greedy, body, exit_block))
        @tasks << LeaveRegion.new(parent)
        @tasks << Terminate.new(IR::RepeatEnd.new(index, head, exit_block))
        @tasks << Build.new(child)
      end

      #: (usize child, bool greedy) -> void
      def uncounted_loop(child, greedy)
        head = @ir.new_block
        @ir.terminate(@block, IR::Goto.new(head))
        body = @ir.new_block
        exit_block = @ir.new_block
        parent = enter_region(IR::LoopRegion.new(nil), head)
        @block = body
        @tasks << GoOn.new(exit_block)
        @tasks << TerminateAt.new(head, IR::Split.new(greedy ? [body, exit_block] : [exit_block, body]))
        @tasks << LeaveRegion.new(parent)
        @tasks << Terminate.new(IR::Goto.new(head))
        @tasks << Build.new(child)
      end

      #: (usize child, bool greedy, u32 max) -> void
      def optionals(child, greedy, max)
        exit_block = @ir.new_block
        @tasks << GoOn.new(exit_block)
        @tasks << Terminate.new(IR::Goto.new(exit_block))
        max.times do
          @tasks << Build.new(child)
          @tasks << OptionalIteration.new(exit_block, greedy)
        end
      end

      #: (IR::region_kind kind, usize entry) -> u32?
      def enter_region(kind, entry)
        parent = @region
        region = @ir.new_region(kind, parent, entry)
        @region = region
        @ir.current_region = region
        parent
      end

      #: (u32? parent) -> void
      def leave_region(parent)
        @region = parent
        @ir.current_region = parent
      end
    end
  end
end
