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

      Match = Data.define

      Subroutine = Data.define(
        :node #: usize
      )

      Return = Data.define

      # @rbs!
      #   type task = TreeReads::Branch | EndCapture | EndAtomic | EndLook
      #             | EndNegLook | Goto | RepeatEnd | Optional | TreeReads::RepeatRest | Match | Subroutine | Return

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
      # @rbs @groups: Array[usize]
      # @rbs @enc: C::Encoding
      # @rbs @analysis: TreeFacts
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
      # @rbs @word_sets: Hash[u32, usize]
      # @rbs @strs: Array[String]
      # @rbs @fixups: Array[fixup]
      # @rbs @stubs: Array[stub]
      # @rbs @stub_starts: Array[usize]
      # @rbs @repeat_exit_points: Array[usize]
      # @rbs @peek_tables: Hash[Lowering::peek_ways, usize]
      # @rbs @all_ways: usize?
      # @rbs @in_subroutine: bool
      # @rbs @subroutines: Array[Builder::subroutine]
      # @rbs @subroutine_indices: Hash[Builder::subroutine, usize]
      # @rbs @subroutine_entries: Array[usize]
      # @rbs @subroutine_calls: Array[usize]

      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Array[usize] groups, C::Encoding enc,
      #   C::EncodingCache encoding_cache, usize pattern_length) -> void
      def initialize(nodes, exprs, groups, enc, encoding_cache, pattern_length)
        @nodes = nodes
        @groups = groups
        @enc = enc
        @parts = Parts.new([], [], ''.b, [], [], [])
        @analysis = TreeFacts.new(nodes, exprs, groups, enc, encoding_cache)
        n = nodes.size
        @ir = IR.new(pattern_length)
        @last_insn = 0
        @num_strs = 0
        @num_sets = 0
        @num_ranges = 0
        @str_heads = {}
        @str_next = []
        @set_heads = {}
        @set_next = []
        @word_sets = {}
        @num_units = 0
        @repeat_exits = []
        @num_places = 0
        @prefilter = Prefilter.none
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
        @frames << Frame.new(Match.new, MATCH_FRAME, FirstBytes::ANYTHING, true, true, false, TreeFacts::PURE)
        @pending << new_point(new_frame(TreeReads.build(0), MATCH_FRAME, true, false), false)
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
        @prefilter = prefilter_of(@analysis.first(0, FirstBytes::ANYTHING), @analysis.first_unit)
      end

      private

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
        if table.nil? && @analysis.units
          table = Prefilter.head_bits(first_unit)
          flags = Runtime::PREFILTER_HEAD_BY_UNITS
        end
        return Prefilter.none if table.nil?

        {
          kind: Runtime::PREFILTER_NONE, str: 0, offset: 0, offset2: 0, min_distance: 0, max_distance: 0,
          flags:, head: head_table(table), min_len: 0, max_to_end: no_bound, max_reach: no_bound
        }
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
        when TreeReads::Branch
          way = task.way
          case way
          when TreeReads::Build
            node = way.node
            if nested_call?(node)
              first = @analysis.first(node, FirstBytes::ANYTHING)
            else
              first = @analysis.first(node, after)
              sure = @analysis.sure?(node) && sure_after
            end
          when TreeReads::ReadSet, TreeReads::ReadFolded then first = @analysis.bits.set(way.ranges)
          when TreeReads::ReadStr, TreeReads::ReadTrie then first = @analysis.bits.str(way.bytes)
          when TreeReads::ReadNothing
            first = after
            sure = sure_after
          end
        when Subroutine then first = @analysis.first(task.node, FirstBytes::ANYTHING)
        when EndCapture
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
        when TreeReads::RepeatRest
          first = @analysis.own(task.node + 1) | after
        when Match
          first = FirstBytes::ANYTHING
          sure = true
        end
        @ir.check_index(@frames.size)
        @frames << Frame.new(task, nxt, first, sure, forward, back, TreeFacts::PURE)
        @frames.size - 1
      end

      #: (usize child, usize exit, u32 left) -> FirstBytes::byte_set
      def optional_first(child, exit, left)
        value = @points[exit].first_bytes
        left.times { value = @analysis.first(child, value) | @points[exit].first_bytes }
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
        @in_subroutine && node[:type] == C::NODE_TYPE_CAPTURE && node[:capture_num].positive? && @analysis.called?(node[:capture_num]) &&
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
          unless known == TreeFacts::PURE
            found = known == TreeFacts::BACKWARD
            break
          end

          path << current
          task = @frames[current].task
          ends = true
          term = TreeFacts::PURE
          case task
          when TreeReads::Branch
            way = task.way
            if way.is_a?(TreeReads::Build)
              term = @analysis.term(way.node)
              ends = term != TreeFacts::PURE
            else
              ends = way.is_a?(TreeReads::ReadTrie)
            end
          when EndCapture, EndAtomic, EndLook then ends = false
          end
          if ends
            found = @frames[current].back || term == TreeFacts::BACKWARD
            break
          end
          current = @frames[current].nxt
        end
        path.each { @frames[it].term_back = found ? TreeFacts::BACKWARD : TreeFacts::TERMINATED }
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
        index = append_str(pieces, len)
        @str_next << head
        @str_heads[key] = index + 1
        index
      end

      #: (Array[String] pieces, usize len) -> usize
      def append_str(pieces, len)
        index = @num_strs
        @ir.check_parts(index + 1)
        @parts.strs << { offset: @parts.bytes.bytesize, len: }
        pieces.each { @parts.bytes << it }
        @num_strs += 1
        index
      end

      # The head table is the last string. Only look for a duplicate if it could fit.
      #: (String table) -> usize
      def head_table(table)
        return str(table) if @parts.bytes.bytesize >= table.bytesize

        append_str([table], table.bytesize)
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

      #: (C::charset_mode_t mode, bool ascii_only) -> usize
      def word_set(mode, ascii_only)
        key = CharSets.builtin_key(C::CHAR_PROP_WORD, mode, ascii_only)
        @word_sets[key] ||= set(@analysis.char_sets.word(mode, ascii_only))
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
        when TreeReads::Branch
          way = task.way
          case way
          when TreeReads::Build then build(way.node, nxt, forward, back)
          when TreeReads::ReadSet
            read_set(way.ranges, forward)
            nxt
          when TreeReads::ReadStr
            read_str(way.bytes, forward)
            nxt
          when TreeReads::ReadNothing then nxt
          when TreeReads::ReadFolded
            read_set(way.ranges, forward)
            read_fold_str(way.rest, way.node, forward)
            nxt
          when TreeReads::ReadTrie then read_trie(way.trie, way.bytes, way.shorter_first, nxt, forward, back)
          end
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
        when TreeReads::RepeatRest
          repeat_rest(task.node, 0, task.max, task.greedy, nxt, forward, back)
        when Subroutine
          return build_capture(task.node, nxt, forward, back) if @nodes[task.node][:type] == C::NODE_TYPE_CAPTURE

          new_frame(TreeReads.build(task.node), nxt, forward, back)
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
          build_literal(i, @analysis.string(i), forward)
          nxt
        when C::NODE_TYPE_CHAR_TYPE
          read_set(@analysis.ranges(i), forward)
          nxt
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
          return push_ways(@analysis.sequence_ways(i, forward), nxt, forward, back) if @analysis.sequences?(i)

          read_set(@analysis.ranges(i), forward)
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
        when C::NODE_TYPE_GROUP then @analysis.child?(i) ? new_frame(TreeReads.build(i + 1), nxt, forward, back) : nxt
        when C::NODE_TYPE_ATOMIC
          after = begin_atomic(nxt, forward, back)
          @analysis.child?(i) ? new_frame(TreeReads.build(i + 1), after, forward, back) : after
        when C::NODE_TYPE_BACK_REF
          build_back_ref(i, forward)
          nxt
        when C::NODE_TYPE_CALL then call_subroutine(node[:capture_num], nxt, forward)
        when C::NODE_TYPE_KEEP
          emit_op(Runtime::OP_KEEP, 0, 0, 0)
          nxt
        when C::NODE_TYPE_CONCAT
          children = @analysis.collect_children(i)
          frame = nxt
          children.size.times do |k|
            frame = new_frame(TreeReads.build(children[forward ? children.size - 1 - k : k]), frame, forward, back)
          end
          frame
        else push_ways(@analysis.alt_ways(i), nxt, forward, back)
        end
      end

      #: (usize nxt, bool forward, bool back) -> u32?
      def build_newline(nxt, forward, back)
        after = begin_atomic(nxt, forward, back)
        push_ways([TreeReads::ReadStr.new(@analysis.reads.crlf), TreeReads::ReadSet.new(@analysis.reads.newlines)], after, forward, back)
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
        parts = @analysis.literal_parts(i)
        parts.size.times do |k|
          part = forward ? parts[k] : parts[parts.size - 1 - k]
          if @analysis.reads.folded_from_others?(part.first, i)
            read_fold_str(part, i, forward)
          else
            read_str(@analysis.reads.encode_all(part), forward)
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
        @analysis.child?(i) ? new_frame(TreeReads.build(i + 1), after, forward, back) : after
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
          word = word_set(node[:charset_mode], node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IS_ASCII_ONLY))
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
        peek = @analysis.peek(i)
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
          return @analysis.child?(i) ? new_frame(TreeReads.build(i + 1), after, look_forward, inner_back) : after
        end

        end_frame = new_frame(EndNegLook.new(look), MATCH_FRAME, look_forward, inner_back)
        body_frame = @analysis.child?(i) ? new_frame(TreeReads.build(i + 1), end_frame, look_forward, inner_back) : end_frame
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

      #: (Array[TreeReads::way] ways, usize nxt, bool forward, bool back) -> u32?
      def push_ways(ways, nxt, forward, back)
        return new_frame(TreeReads::Branch.new(ways[0]), nxt, forward, back) if ways.size == 1

        if ways.empty?
          flush_strs
          emit(Runtime::OP_FAIL, 0, 0, 0)
          return nil
        end

        join = new_point(nxt, !@frames[nxt].sure)
        to_join = new_frame(Goto.new(join), MATCH_FRAME, forward, back)
        entries = ways.map { new_point(new_frame(TreeReads::Branch.new(it), to_join, forward, back), false) }
        split(entries, back)
      end

      #: (usize trie, String bytes, bool shorter_first, usize nxt, bool forward, bool back) -> u32?
      def read_trie(trie, bytes, shorter_first, nxt, forward, back)
        read_str(bytes, forward)
        ways = @analysis.reads.trie_branches(trie, forward, shorter_first)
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
        return nxt if @analysis.rewrites.vacant?(i)

        index, min = @analysis.rewrites.reduce_nested(i)
        node = @nodes[index]
        max = FlatNodes.upper_bound(node)
        greedy = node[:quantifier_type] != C::QUANTIFIER_TYPE_RELUCTANT
        after = nxt
        after = begin_atomic(nxt, forward, back) if node[:quantifier_type] == C::QUANTIFIER_TYPE_POSSESSIVE
        child = index + 1
        return repeat_rest(index, min, max, greedy, after, forward, back) unless @analysis.rewrites.unrolled?(child, min)

        frame = after
        if max.nil? || max != min
          frame = new_frame(TreeReads::RepeatRest.new(index, max.nil? ? nil : max - min, greedy), after, forward, back)
        end
        min.times { frame = new_frame(TreeReads.build(child), frame, forward, back) }
        frame
      end

      #: (usize node, u32 min, u32? max, bool greedy, usize nxt, bool forward, bool back) -> u32?
      def repeat_rest(node, min, max, greedy, nxt, forward, back)
        child = node + 1
        case @analysis.rewrites.rest_kind(child, min, max)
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
        body = new_point(new_frame(TreeReads.build(child), after, forward, back), false)
        split(greedy ? [body, exit_point] : [exit_point, body], back)
      end

      # The set of the loop of a character that `x` makes, or `nil`.
      #
      #: (usize x) -> u32?
      def lone_set(x)
        return nil unless @analysis.single_op?(x) && @analysis.term(x) == TreeFacts::PURE

        nodes = @nodes
        i = x
        loop do
          node = nodes[i]
          case node[:type]
          when C::NODE_TYPE_GROUP then i += 1
          when C::NODE_TYPE_CONCAT
            @analysis.collect_children(i).each { |child| i = child if @analysis.single_op?(child) }
          when C::NODE_TYPE_QUANTIFIER
            index, = @analysis.rewrites.reduce_nested(i)
            return nil unless nodes[index][:quantifier_type] != C::QUANTIFIER_TYPE_POSSESSIVE

            i = index + 1
          when C::NODE_TYPE_ALT
            ways = @analysis.alt_ways(i)
            way = ways[0]
            case way
            when TreeReads::ReadSet then return set(way.ranges)
            when TreeReads::Build then i = way.node
            else return nil
            end
          when C::NODE_TYPE_LITERAL, C::NODE_TYPE_CHAR_NAME
            bytes = node[:type] == C::NODE_TYPE_LITERAL ? node[:buf] : @analysis.string(i)
            if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
              part = @analysis.literal_parts(i)[0]
              return nil if @analysis.reads.folded_from_others?(part.first, i)

              bytes = @analysis.reads.encode_all(part)
            end
            char = C.scheme_next(C.encoding_t(@enc)[:scheme], bytes)
            return nil unless char[:status] == C::CHAR_VALID && char[:len] == bytes.bytesize

            return set([char[:code]..char[:code]])
          when C::NODE_TYPE_CHAR_TYPE then return set(@analysis.ranges(i))
          when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
            return @analysis.sequences?(i) ? nil : set(@analysis.ranges(i))
          when C::NODE_TYPE_DOT
            return set([0..CodeRanges::MAX_CODE]) if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE)

            return set([0..(Lowering::NEWLINE - 1), (Lowering::NEWLINE + 1)..CodeRanges::MAX_CODE])
          else return nil
          end
        end
        nil
      end

      #: (usize child, bool greedy, usize nxt, bool forward, bool back) -> u32?
      def uncounted_loop(child, greedy, nxt, forward, back)
        exit_point = new_point(nxt, false)
        char_set = greedy && !back ? lone_set(child) : nil
        index = @loops.size
        @loops << Loop.new(0, exit_point, greedy, nil, char_set, back, false)
        head = new_head(@analysis.own(child) | @points[exit_point].first_bytes, true, index)
        body_frame = new_frame(TreeReads.build(child), new_frame(Goto.new(head), MATCH_FRAME, forward, back), forward, back)
        @loops[index].body = new_point(body_frame, false)
        goto(head)
      end

      #: (usize child, u32 min, u32? max, bool greedy, usize nxt, bool forward, bool back) -> u32?
      def counted_repeat(child, min, max, greedy, nxt, forward, back)
        checks_empty = @analysis.nullable.nullable?(child)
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
        head = new_head(@analysis.own(child) | @points[exit_point].first_bytes, !fixed, index)
        body_frame = new_frame(TreeReads.build(child), new_frame(RepeatEnd.new(repeat, head), MATCH_FRAME, forward, back),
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
