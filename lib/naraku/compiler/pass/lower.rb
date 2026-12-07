# frozen_string_literal: true

module Naraku
  class Compiler
    # Lowers the IR to a program of the virtual machine, with the memo
    # locations of the program.
    class Lowering # :nodoc:
      # @rbs!
      #   # In the order of `ink_opcode_t`.
      #   type opcode = :match | :fail | :jump | :push | :loop_set | :split_peek | :loop_peek | :memo | :str | :set
      #               | :any | :any_but_newline | :grapheme_cluster | :str_fold | :str_back | :set_back | :any_back
      #               | :any_but_newline_back | :grapheme_cluster_back | :str_fold_back | :begin_line | :end_line
      #               | :begin_string | :end_string | :end_string_loose | :begin_matching | :peek | :word_boundary
      #               | :not_word_boundary | :grapheme_boundary | :not_grapheme_boundary | :capture_begin
      #               | :capture_end | :capture_end_back | :keep | :back_ref | :back_ref_back | :back_ref_fold
      #               | :back_ref_fold_back | :jump_if_set | :back_ref_level | :back_ref_level_back
      #               | :back_ref_level_fold | :back_ref_level_fold_back | :jump_if_set_level | :repeat_init
      #               | :repeat_greedy | :repeat_lazy | :loop_enter | :repeat_end | :atomic_begin | :atomic_end
      #               | :look_begin | :look_end | :neg_look_begin | :neg_look_end | :shortest_match_begin
      #               | :shortest_match_from | :shortest_match_end | :before_shortest_match
      #               | :loop_before_shortest_match | :call | :return
      #
      #   # The operands that it does not have are 0. Its labels are the
      #   # indices of the units of 8 bytes of the instructions.
      #   %a{fields: op a b c}
      #   type insn = [opcode, u32, u32, u32]
      #
      #   type label_kind = :block | :stub
      #
      #   %a{fields: kind index}
      #   type label = [label_kind, usize]
      #
      #   # An operand of an instruction that is a label, fixed when the label
      #   # is placed.
      #   %a{fields: insn operand label}
      #   type fixup = [usize, usize, label]
      #
      #   # A stub of the choice of the branches of `targets` from `from`.
      #   %a{fields: block targets from rest}
      #   type stub = [usize, Array[usize], usize, Array[FirstBytes::byte_set]]
      #
      #   %a{fields: op operand body exit}
      #   type char_loop = [opcode, usize, usize, usize]
      #
      #   # A memo location laid out and memoized.
      #   %a{fields: insn block}
      #   type memoized = [usize, usize]
      #
      #   # `captures` is whether its record has the groups set.
      #   %a{fields: dep_begin num_deps look_end captures}
      #   type memo_location = [usize, usize, usize?, bool]
      #
      #   %a{fields: locations deps linear}
      #   type memoization = [Array[memo_location], Array[MemoLocations::dep], bool]

      # The most keys of the memo locations of a program for each position.
      MAX_MEMO_KEYS = (1 << 32) - 1 #: u64

      # 64 bytes of the memo table for each byte of the string, as a key is a
      # bit for each position.
      DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR = 512 #: u64

      NEWLINE = 0x0A #: u32

      # The operand `memo` of an instruction that is not a memo location.
      NO_MEMO = 0xFF_FFFF #: u32

      # With the strings and the sets that the lowering adds to it.
      attr_reader :ir #: IR

      attr_reader :insns #: Array[insn]

      # 0 for a repetition not laid out.
      attr_reader :repeat_exits #: Array[usize]

      # The units of 8 bytes of the instructions.
      attr_reader :num_units #: usize

      # @rbs @optimize: bool
      # @rbs @max_linear_keys: u64
      # @rbs @memo_places: Hash[usize, bool]
      # @rbs @memo_deps: Array[MemoLocations::location?]
      # @rbs @memo: Array[memoized]
      # @rbs @places: usize
      # @rbs @location: usize?
      # @rbs @look_ends: Array[usize?]
      # @rbs @fixups: Array[fixup]
      # @rbs @exit_labels: Array[label?]
      # @rbs @block_starts: Array[usize?]
      # @rbs @stub_starts: Array[usize]
      # @rbs @stubs: Array[stub]
      # @rbs @enc: C::Encoding
      # @rbs @first_bytes: FirstBytes?
      # @rbs @char_loops: Array[char_loop?]
      # @rbs @rotated: Array[usize?]
      # @rbs @layout: Array[usize]
      # @rbs @position: Array[usize?]

      # With `optimize` false, each choice is pushed, and the heads of the
      # loops are before their bodies.
      #
      #: (IR ir, Hash[usize, bool] memo_places, Hash[usize, MemoLocations::location] memo_locations,
      #   FirstBytes? first_bytes, u64 max_linear_keys, bool optimize) -> void
      def initialize(ir, memo_places, memo_locations, first_bytes, max_linear_keys, optimize)
        @ir = ir
        @optimize = optimize
        @max_linear_keys = max_linear_keys
        @memo_places = memo_places
        @memo_deps = Array.new(ir.blocks.size, nil)
        memo_locations.each { |block, location| @memo_deps[block] = location }
        @first_bytes = first_bytes
        # `@places` counts the memo locations laid out, memoized or not;
        # `@location` is the block laid out while its memo location is not
        # placed.
        @memo = []
        @places = 0
        @location = nil
        @look_ends = Array.new(ir.num_looks, nil)
        @insns = []
        @num_units = 0
        @fixups = []
        @exit_labels = Array.new(ir.repeats.size, nil)
        @repeat_exits = Array.new(ir.repeats.size, 0)
        @block_starts = Array.new(ir.blocks.size, nil)
        @stub_starts = []
        @stubs = []
      end

      #: (C::Encoding enc) -> void
      def lower_program(enc)
        @enc = enc
        first_bytes = @first_bytes
        @char_loops = first_bytes.nil? ? Array.new(@ir.blocks.size, nil) : char_loops
        @rotated = @optimize ? rotated_loops : Array.new(@ir.blocks.size, nil)
        @layout = layout
        @position = Array.new(@ir.blocks.size, nil)
        @layout.each_with_index { |block, i| @position[block] = i }
        @layout.each { emit_block(it) }
        emit_stubs
        @fixups.each { |at, operand, target| fix(at, operand, start_of(target)) }
        @exit_labels.each_with_index do |target, repeat|
          @repeat_exits[repeat] = start_of(target) unless target.nil?
        end
        @fixups.clear
        @exit_labels.clear
        @block_starts.clear
        @stub_starts.clear
        @stubs.clear
        @char_loops.clear
        @rotated.clear
        @layout.clear
        @position.clear
      end

      # The memo locations of the program, set as the operands `memo` of their
      # instructions. The locations of the same dependencies share them, as
      # many locations in the same atomic groups or repetitions have the same
      # long list. The locations beyond the most keys of a program are not
      # memoized.
      #
      # The program is memoized so that `linear_time?` is true if each memo
      # location is memoized, its keys depend on the values of no groups (a
      # bit of a group doubles the keys), the keys of all the locations are at
      # most `max_linear_memo_keys_per_char`, and the pattern has no call,
      # absence operator, back reference nor condition with a level. A
      # location skipped while the iteration of a repetition began at the
      # position is reached from a key of the head of the repetition a number
      # of times bounded by the pattern, as the empty iterations in a row are.
      #
      # The limit is of the memory. A dependency on the iterations left takes
      # the bits of the most iterations left, but the matching may still reach
      # such a key once for each number of the iterations left, so the time
      # for each position is bounded by the numbers of the iterations of the
      # repetitions, as if they were written out, and not by the limit.
      #
      #: () -> memoization
      def memoization
        locations = [] #: Array[memo_location]
        deps = [] #: Array[MemoLocations::dep]
        starts = {} #: Hash[Array[MemoLocations::dep], usize]
        keys = 0 #: u64
        linear = linear_constructs?
        @memo.each do |insn, block|
          location = @memo_deps[block]
          raise 'a memo location without its dependencies' if location.nil?

          block_deps, look, captures = location
          n = MemoLocations.keys(block_deps, look, @ir.repeats)
          if n > MAX_MEMO_KEYS - keys
            linear = false
            next
          end

          keys += n
          linear = false if block_deps.any? { it[0] == MemoLocations::GROUP }
          start = starts[block_deps] ||= add_deps(deps, block_deps)
          fix(insn, memo_operand(@insns[insn][0]), locations.size)
          locations << [start, block_deps.size, look_end(look), captures]
        end
        linear = linear && locations.size == @places && keys <= @max_linear_keys
        @memo.clear
        @memo_deps.clear
        @look_ends.clear
        [locations, deps, linear]
      end

      private

      #: (Array[MemoLocations::dep] deps, Array[MemoLocations::dep] list) -> usize
      def add_deps(deps, list)
        start = deps.size
        list.each { deps << it }
        start
      end

      #: (usize? look) -> usize?
      def look_end(look)
        return nil if look.nil?

        look_end = @look_ends[look]
        raise 'the end of a lookaround is not laid out' if look_end.nil?

        look_end
      end

      #: () -> bool
      def linear_constructs?
        @ir.blocks.each do |block|
          case block.term
          when IR::Call, IR::ShortestMatch, IR::IfSetLevel then return false
          end
          block.ops.each { return false if back_ref?(it) }
        end
        true
      end

      #: (IR::op op) -> bool
      def back_ref?(op)
        case op
        when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack, IR::BackRefLevel, IR::BackRefLevelBack,
             IR::BackRefLevelFold, IR::BackRefLevelFoldBack
          true
        else false
        end
      end

      # The order of the blocks: each one is followed, if it can be, by the
      # block it goes to first. The head of a loop of `@rotated` waits for the
      # block that goes back to it, so that each iteration goes on to the head
      # with no jump.
      #
      #: () -> Array[usize]
      def layout
        order = [] #: Array[usize]
        placed = Array.new(@ir.blocks.size, false)
        waiting = Array.new(@ir.blocks.size, false)
        pending = [0] #: Array[usize]
        until pending.empty?
          block = pending.pop
          loop do
            break if placed[block]

            body = @rotated[block]
            if body && !waiting[block]
              waiting[block] = true
              pending << block
              block = body
              next
            end

            placed[block] = true
            order << block
            # The iteration of a loop of a character is not placed.
            char_loop = @char_loops[block]
            successors = char_loop.nil? ? @ir.successors(@ir.blocks[block].term) : [char_loop.last]
            i = successors.size
            while i > 1
              i -= 1
              pending << successors[i]
            end
            break if successors.empty?

            block = successors[0]
          end
        end
        order
      end

      # A block with a memo location begins with it: the instruction of the
      # head of a loop that visits the memo table if the block begins with
      # one, MEMO otherwise.
      #
      #: (usize block) -> void
      def emit_block(block)
        @block_starts[block] = @num_units
        ops = simplify(block)
        @location = @memo_places.key?(block) ? block : nil
        if @location
          @places += 1
          in_head = ops.empty? && loop_head?(block)
          emit(:memo, NO_MEMO, 0, 0) if !in_head && memo_location
        end
        ops.each { emit_op(it) }
        emit_term(@ir.blocks[block].term, block)
      end

      # With the optimizations, without the PEEKs that tell nothing (the
      # matching after them fails from each byte they fail at), and with the
      # strings next to each other made one.
      #
      #: (usize block) -> Array[IR::op]
      def simplify(block)
        ops = @ir.blocks[block].ops
        first_bytes = @first_bytes
        return ops if first_bytes.nil?

        unless FirstBytes.backward?(@ir, block)
          after = first_bytes.after_ops(block)
          kept = [] #: Array[IR::op]
          ops.each_with_index do |op, i|
            kept << op unless op.is_a?(IR::Peek) && first_bytes.peek_bits(op.table).allbits?(after[i])
          end
          after.clear
          ops = kept
        end
        joined = [] #: Array[IR::op]
        i = 0 #: usize
        while i < ops.size
          op = ops[i]
          run = i + 1
          run += 1 while run < ops.size && op.is_a?(IR::Str) && ops[run].is_a?(IR::Str)
          op = IR::Str.new(@ir.str(joined_strs(ops, i, run))) if run > i + 1
          joined << op
          i = run
        end
        joined
      end

      #: (Array[IR::op] ops, usize first, usize last) -> String
      def joined_strs(ops, first, last)
        bytes = [] #: Array[u8]
        i = first
        while i < last
          op = ops[i]
          if op.is_a?(IR::Str)
            str = @ir.strs[op.str]
            str.bytesize.times { bytes << str.getbyte(it) }
          end
          i += 1
        end
        bytes.pack('C*')
      end

      # The stubs of the choices of more than one branch, after the blocks.
      #
      #: () -> void
      def emit_stubs
        i = 0 #: usize
        while i < @stubs.size
          block, targets, from, rest = @stubs[i]
          @stub_starts << @num_units
          choose(targets, from, rest, block)
          emit(:jump, 0, 0, 0)
          label_operand(1, label(targets[from]))
          i += 1
        end
      end

      #: (IR::op op) -> void
      def emit_op(op)
        case op
        when IR::Str then emit(:str, op.str, 0, 0)
        when IR::CharSet then emit(:set, op.set, 0, 0)
        when IR::Any then emit(:any, 0, 0, 0)
        when IR::AnyButNewline then emit(:any_but_newline, 0, 0, 0)
        when IR::GraphemeCluster then emit(:grapheme_cluster, op.mode, 0, 0)
        when IR::StrFold then emit(:str_fold, op.fold_str, op.fold, 0)
        when IR::StrBack then emit(:str_back, op.str, 0, 0)
        when IR::CharSetBack then emit(:set_back, op.set, 0, 0)
        when IR::AnyBack then emit(:any_back, 0, 0, 0)
        when IR::AnyButNewlineBack then emit(:any_but_newline_back, 0, 0, 0)
        when IR::StrFoldBack then emit(:str_fold_back, op.fold_str, op.fold, 0)
        when IR::GraphemeClusterBack then emit(:grapheme_cluster_back, op.mode, 0, 0)
        when IR::Assert then emit(assertion_opcode(op.assertion), 0, 0, 0)
        when IR::Peek then emit(:peek, op.table, 0, 0)
        when IR::WordBoundary then emit(:word_boundary, op.set, 0, 0)
        when IR::NotWordBoundary then emit(:not_word_boundary, op.set, 0, 0)
        when IR::GraphemeBoundary then emit(:grapheme_boundary, op.mode, 0, 0)
        when IR::NotGraphemeBoundary then emit(:not_grapheme_boundary, op.mode, 0, 0)
        when IR::CaptureBegin then emit(:capture_begin, op.group, 0, 0)
        when IR::CaptureEnd then emit(:capture_end, op.group, 0, 0)
        when IR::CaptureEndBack then emit(:capture_end_back, op.group, 0, 0)
        when IR::BackRef then emit(:back_ref, op.groups, 0, 0)
        when IR::BackRefBack then emit(:back_ref_back, op.groups, 0, 0)
        when IR::BackRefFold then emit(:back_ref_fold, op.groups, op.fold, 0)
        when IR::BackRefFoldBack then emit(:back_ref_fold_back, op.groups, op.fold, 0)
        when IR::BackRefLevel then emit(:back_ref_level, op.groups, op.level, 0)
        when IR::BackRefLevelBack then emit(:back_ref_level_back, op.groups, op.level, 0)
        when IR::BackRefLevelFold then emit(:back_ref_level_fold, op.groups, op.fold, op.level)
        when IR::BackRefLevelFoldBack then emit(:back_ref_level_fold_back, op.groups, op.fold, op.level)
        when IR::Keep then emit(:keep, 0, 0, 0)
        when IR::RepeatInit then emit(:repeat_init, op.repeat, 0, 0)
        when IR::AtomicBegin then emit(:atomic_begin, op.atomic, 0, 0)
        when IR::AtomicEnd then emit(:atomic_end, op.atomic, 0, 0)
        when IR::LookBegin then emit(:look_begin, op.look, 0, 0)
        when IR::LookEnd
          @look_ends[op.look] = @num_units
          emit(:look_end, op.look, 0, 0)
        when IR::ShortestMatchFrom then emit(:shortest_match_from, op.shortest_match, 0, 0)
        when IR::BeforeShortestMatch then emit(:before_shortest_match, op.shortest_match, 0, 0)
        end
      end

      #: (IR::assertion assertion) -> opcode
      def assertion_opcode(assertion)
        case assertion # rubocop:disable Style/HashLikeCase
        when :begin_line then :begin_line
        when :end_line then :end_line
        when :begin_string then :begin_string
        when :end_string then :end_string
        when :end_string_loose then :end_string_loose
        when :begin_matching then :begin_matching
        end
      end

      #: (IR::term? term, usize block) -> void
      def emit_term(term, block)
        char_loop = @char_loops[block]
        unless char_loop.nil?
          op, operand, body, out = char_loop
          first_bytes = @first_bytes
          raise 'a loop of a character without the first bytes' if first_bytes.nil?

          memo_location
          emit(op, operand, peek_str(peek_table(first_bytes[body], first_bytes[out])), NO_MEMO)
          jump(out, block)
          return
        end

        case term
        when IR::Goto then jump(term.block, block)
        when IR::Split then split(term.blocks, block)
        when IR::Repeat
          memo_location
          emit(term.greedy ? :repeat_greedy : :repeat_lazy, term.repeat, NO_MEMO, 0)
          @exit_labels[term.repeat] = label(term.exit)
          emit(:loop_enter, term.repeat, 0, 0)
          raise 'the body of a repetition is not after its head' unless placed_next?(block, term.body)
        when IR::RepeatEnd
          emit(:repeat_end, term.repeat, 0, 0)
          label_operand(2, label(term.head))
        when IR::NegLook
          emit(:neg_look_begin, term.look, 0, 0)
          label_operand(2, label(term.after))
          jump(term.body, block)
        when IR::NegLookEnd
          @look_ends[term.look] = @num_units
          emit(:neg_look_end, term.look, 0, 0)
        when IR::IfSet
          emit(:jump_if_set, term.group, 0, 0)
          label_operand(2, label(term.yes))
          jump(term.no, block)
        when IR::IfSetLevel
          emit(:jump_if_set_level, term.group, term.level, 0)
          label_operand(3, label(term.yes))
          jump(term.no, block)
        when IR::Call
          emit(:call, 0, 0, 0)
          label_operand(1, label(term.target))
          jump(term.after, block)
        when IR::Return then emit(:return, 0, 0, 0)
        when IR::ShortestMatch
          emit(:shortest_match_begin, term.shortest_match, 0, 0)
          label_operand(2, label(term.after))
          jump(term.body, block)
        when IR::ShortestMatchEnd then emit(:shortest_match_end, term.shortest_match, 0, 0)
        when IR::Match then emit(:match, 0, 0, 0)
        when IR::Fail then emit(:fail, 0, 0, 0)
        else raise 'a block without its terminator'
        end
      end

      #: (usize target, usize block) -> void
      def jump(target, block)
        to = @ir.through(target)
        return if placed_next?(block, target) || placed_next?(block, to)

        emit(:jump, 0, 0, 0)
        label_operand(1, label(to))
      end

      # A choice of more than one branch is a stub at the end, which pushes
      # the rest in turn. Two branches whose second one is the next block (the
      # head of a loop after its body) are LOOP_PEEK.
      #
      #: (Array[usize] targets, usize block) -> void
      def split(targets, block)
        case targets.size
        when 0 then emit(:fail, 0, 0, 0)
        when 1 then jump(targets[0], block)
        else
          rest = rest_bytes(targets, block)
          location = @location
          if !location.nil? && location == block && loop_peek?(block, targets)
            memo_location
            emit(:loop_peek, peek_str(table(targets, 0, rest)), 0, NO_MEMO)
            label_operand(2, label(@ir.through(targets[0])))
          else
            choose(targets, 0, rest, block)
            jump(targets[0], block)
          end
        end
      end

      # The choice of the branches of `targets` after the one at `from`:
      # pushed, or by the byte at the position if the first bytes of the
      # branches tell more than that both may succeed. The stub of the branches
      # after the next one shares `rest` and `targets`, so that a choice takes
      # the memory and the time of its branches.
      #
      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest, usize block) -> void
      def choose(targets, from, rest, block)
        target =
          targets.size - from == 2 ? label(@ir.through(targets[from + 1])) : stub(targets, from + 1, rest, block)
        table = table(targets, from, rest)
        if table.nil?
          emit(:push, 0, 0, 0)
          label_operand(1, target)
        else
          emit(:split_peek, @ir.str(table), 0, 0)
          label_operand(2, target)
        end
      end

      # The first bytes of the branches from each one to the last; an empty
      # array where the choice is not by the byte at the position.
      #
      #: (Array[usize] targets, usize block) -> Array[FirstBytes::byte_set]
      def rest_bytes(targets, block)
        first_bytes = @first_bytes
        return [] if first_bytes.nil? || FirstBytes.backward?(@ir, block)

        rest = Array.new(targets.size + 1, 0) #: Array[FirstBytes::byte_set]
        i = targets.size
        while i.positive?
          i -= 1
          rest[i] = rest[i + 1] | first_bytes[targets[i]]
        end
        rest
      end

      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest) -> String?
      def table(targets, from, rest)
        first_bytes = @first_bytes
        return nil if first_bytes.nil? || rest.empty?

        peek_table(first_bytes[targets[from]], rest[from + 1])
      end

      # The table of SPLIT_PEEK of a branch whose first bytes are `a` (bit 0)
      # and of the others, `b` (bit 1), or `nil` if both may succeed from each.
      #
      #: (FirstBytes::byte_set a, FirstBytes::byte_set b) -> String?
      def peek_table(a, b)
        return nil if (a & b) == FirstBytes::ANYTHING

        table = [] #: Array[u8]
        257.times do |byte|
          bit = 1 << byte #: FirstBytes::byte_set
          first_way = a.anybits?(bit) ? 1 : 0 #: u8
          rest_way = b.anybits?(bit) ? 2 : 0 #: u8
          table << (first_way | rest_way)
        end
        table.pack('C*')
      end

      #: (String? table) -> usize
      def peek_str(table)
        return @ir.str(table) unless table.nil?

        all_ways = Array.new(257, 3) #: Array[u8]
        @ir.str(all_ways.pack('C*'))
      end

      # The heads of the loops (but the loops of a character) that are laid
      # out after their bodies, with the first block of the body.
      #
      #: () -> Array[usize?]
      def rotated_loops
        loops = Array.new(@ir.blocks.size, nil) #: Array[usize?]
        @ir.regions.each_with_index do |region, index|
          head = region.entry
          next unless region.kind.is_a?(IR::LoopRegion) && @char_loops[head].nil?

          head_block = @ir.blocks[head]
          next unless head_block.ops.empty?

          term = head_block.term
          next unless term.is_a?(IR::Split) && term.blocks.size == 2

          term.blocks.each do |body|
            next unless in_region?(@ir.blocks[body].region, index)

            loops[head] = body
            break
          end
        end
        loops
      end

      #: (usize? region, usize outer) -> bool
      def in_region?(region, outer)
        current = region
        current = @ir.regions[current].parent until current.nil? || current == outer
        !current.nil? && current == outer
      end

      # The heads of the greedy loops of a character, not where the matching
      # moves backward. Each runs again from itself, so the head has no
      # operations.
      #
      #: () -> Array[char_loop?]
      def char_loops
        loops = Array.new(@ir.blocks.size, nil) #: Array[char_loop?]
        @ir.blocks.each_with_index do |head_block, head|
          term = head_block.term
          next unless term.is_a?(IR::Split) && term.blocks.size == 2 && head_block.ops.empty?

          body = term.blocks[0]
          out = term.blocks[1]
          back = @ir.blocks[body].term
          next unless back.is_a?(IR::Goto) && back.block == head && !FirstBytes.backward?(@ir, head)

          loops[head] = char_loop(@ir.blocks[body].ops, body, out)
        end
        loops
      end

      #: (Array[IR::op] ops, usize body, usize out) -> char_loop?
      def char_loop(ops, body, out)
        if ops.size == 1
          set = char_set_of(ops[0])
          return nil if set.nil?

          return [:loop_set, set, body, out]
        end
        return nil unless ops.size == 2 && ops[0].is_a?(IR::Any)

        second = ops[1]
        return nil unless second.is_a?(IR::BeforeShortestMatch)

        [:loop_before_shortest_match, second.shortest_match, body, out]
      end

      #: (IR::op op) -> usize?
      def char_set_of(op)
        case op
        when IR::CharSet then op.set
        when IR::Any then @ir.set([0..CodeRanges::MAX_CODE])
        when IR::AnyButNewline then @ir.set([0..(NEWLINE - 1), (NEWLINE + 1)..CodeRanges::MAX_CODE])
        when IR::Str
          bytes = @ir.strs[op.str]
          char = C.scheme_next(C.encoding_t(@enc)[:scheme], bytes)
          @ir.set([char[:code]..char[:code]]) if char[:status] == C::CHAR_VALID && char[:len] == bytes.bytesize
        end
      end

      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest, usize block) -> label
      def stub(targets, from, rest, block)
        @stubs << [block, targets, from, rest]
        [:stub, @stubs.size - 1]
      end

      # Whether the first instruction of the terminator of `block` is that of
      # the head of a loop, which visits the memo table.
      #
      #: (usize block) -> bool
      def loop_head?(block)
        term = @ir.blocks[block].term
        !@char_loops[block].nil? || term.is_a?(IR::Repeat) || (term.is_a?(IR::Split) && loop_peek?(block, term.blocks))
      end

      #: (usize block, Array[usize] targets) -> bool
      def loop_peek?(block, targets)
        @optimize && targets.size == 2 && !placed_next?(block, targets[0]) && placed_next?(block, targets[1])
      end

      # The next instruction is the memo location of the block laid out, if
      # it has one not placed yet and it is memoized.
      #
      #: () -> bool
      def memo_location # rubocop:disable Naming/PredicateMethod
        location = @location
        @location = nil
        return false if location.nil? || @memo_deps[location].nil?

        @memo << [@insns.size, location]
        true
      end

      #: (usize block, usize target) -> bool
      def placed_next?(block, target)
        position = @position[block]
        raise 'the block is not laid out' if position.nil?

        position + 1 < @layout.size && @layout[position + 1] == target
      end

      #: (usize block) -> label
      def label(block) = [:block, block]

      #: (label target) -> usize
      def start_of(target)
        kind, index = target
        return @stub_starts[index] if kind == :stub

        start = @block_starts[index]
        raise 'a label of a block that is not laid out' if start.nil?

        start
      end

      #: (opcode op, u32 a, u32 b, u32 c) -> void
      def emit(op, a, b, c)
        @insns << [op, a, b, c]
        @num_units += units(op)
      end

      # Two units for the instructions of three operands.
      #
      #: (opcode op) -> usize
      def units(op)
        case op
        when :loop_set, :loop_peek, :loop_before_shortest_match, :back_ref_level_fold, :back_ref_level_fold_back,
             :jump_if_set_level
          2
        else 1
        end
      end

      #: (opcode op) -> usize
      def memo_operand(op)
        case op
        when :memo then 1
        when :repeat_greedy, :repeat_lazy then 2
        else 3
        end
      end

      # The operand `operand` of the last instruction is the label `target`.
      #
      #: (usize operand, label target) -> void
      def label_operand(operand, target)
        @fixups << [@insns.size - 1, operand, target]
      end

      #: (usize at, usize operand, usize pc) -> void
      def fix(at, operand, pc)
        case operand
        when 1 then @insns[at][1] = pc
        when 2 then @insns[at][2] = pc
        else @insns[at][3] = pc
        end
      end
    end
  end
end
