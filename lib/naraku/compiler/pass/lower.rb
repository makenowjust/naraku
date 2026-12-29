# frozen_string_literal: true

module Naraku
  class Compiler
    # Lowers the IR to the instructions of a program of the virtual machine,
    # in the words of the engine, with the memo locations of the program.
    # @nodoc
    class Lowering # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   type label_kind = :block | :stub
      #
      #   # @kikyo fields: kind index
      #   type label = [label_kind, usize]
      #
      #   # @kikyo fields: insn operand label
      #   type fixup = [usize, usize, label]
      #
      #   # @kikyo fields: block targets from rest
      #   type stub = [usize, Array[usize], usize, Array[FirstBytes::byte_set]]
      #
      #   # @kikyo fields: op operand body exit
      #   type char_loop = [Runtime::opcode_t, usize, usize, usize]
      #
      #   # @kikyo fields: insn block
      #   type memoized = [usize, usize]
      #
      #   # @kikyo fields: dep_begin num_deps look_end captures
      #   type memo_location = [usize, usize, u32?, bool]
      #
      #   # @kikyo fields: first rest
      #   type peek_ways = [FirstBytes::byte_set, FirstBytes::byte_set]
      #
      #   # @kikyo fields: locations deps linear
      #   type memoization = [Array[memo_location], Array[MemoLocations::dep], bool]

      MAX_MEMO_KEYS = (1 << 32) - 1 #: u64

      # No limit, for compatibility: `linear_time?` of Onigmo depends only on the structure of the pattern.
      DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR = MAX_MEMO_KEYS #: u64

      NEWLINE = 0x0A #: u32

      attr_reader :ir #: IR

      # 0 for a repetition not laid out.
      attr_reader :repeat_exits #: Array[usize]

      attr_reader :num_units #: usize

      # The memo locations laid out, memoized or not.
      attr_reader :num_places #: usize

      attr_reader :insns #: Array[Runtime::insn_t]

      attr_reader :memo #: memoization

      # Whether a memo location is in a lookbehind.
      attr_reader :memo_backward #: bool

      attr_reader :prefilter #: Runtime::prefilter_t

      attr_reader :nfa #: Automaton::nfa?

      attr_reader :nfa_too_large #: bool

      attr_reader :absences #: Automaton::absences?

      # @rbs @last_insn: usize
      # @rbs @optimize: bool
      # @rbs @max_linear_keys: u64
      # @rbs @memo_places: Hash[usize, bool]
      # @rbs @memo_deps: Array[MemoLocations::location?]
      # @rbs @memoized: Array[memoized]
      # @rbs @location: u32?
      # @rbs @look_ends: Array[u32?]
      # @rbs @fixups: Array[fixup]
      # @rbs @exit_labels: Array[label?]
      # @rbs @block_starts: Array[u32?]
      # @rbs @stub_starts: Array[usize]
      # @rbs @stubs: Array[stub]
      # @rbs @enc: C::Encoding
      # @rbs @first_bytes: FirstBytes?
      # @rbs @char_loops: Array[char_loop?]
      # @rbs @next_block: u32?
      # @rbs @peek_tables: Hash[peek_ways, usize]
      # @rbs @all_ways: usize?
      # @rbs @any_set: usize?
      # @rbs @any_but_newline_set: usize?

      #: (IR ir, Hash[usize, bool] memo_places, Hash[usize, MemoLocations::location] memo_locations,
      #   FirstBytes? first_bytes, u64 max_linear_keys, bool optimize) -> void
      def initialize(ir, memo_places, memo_locations, first_bytes, max_linear_keys, optimize)
        @ir = ir
        @insns = []
        @last_insn = 0
        @optimize = optimize
        @max_linear_keys = max_linear_keys
        @memo_places = memo_places
        @memo_deps = Array.new(ir.blocks.size, nil)
        memo_locations.each { |block, location| @memo_deps[block] = location }
        @first_bytes = first_bytes
        @memoized = []
        @num_places = 0
        @memo = [[], [], false]
        @memo_backward = false
        @prefilter = Prefilter.none
        @nfa = nil
        @nfa_too_large = false
        @absences = nil
        @location = nil
        @look_ends = Array.new(ir.num_looks, nil)
        @num_units = 0
        @fixups = []
        @exit_labels = Array.new(ir.repeats.size, nil)
        @repeat_exits = Array.new(ir.repeats.size, 0)
        @stub_starts = []
        @stubs = []
        @peek_tables = {}
        @all_ways = nil
        @any_set = nil
        @any_but_newline_set = nil
      end

      #: (C::Encoding enc) -> void
      def lower_program(enc)
        @enc = enc
        first_bytes = @first_bytes
        @char_loops = first_bytes.nil? ? Array.new(@ir.blocks.size, nil) : char_loops
        order = layout
        @block_starts = Array.new(@ir.blocks.size, nil)
        order.each_with_index do |block, i|
          @next_block = i + 1 < order.size ? order[i + 1] : nil
          emit_block(block)
        end
        order.clear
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
        @peek_tables.clear
      end

      # The locations beyond `MAX_MEMO_KEYS` are not memoized. The program is
      # linear if each location is memoized, no key depends on a group, the
      # keys are at most `max_linear_memo_keys_per_char`, and the pattern has no
      # call, absence operator, back reference nor condition with a level.
      #
      # The limit is of the memory: the time for each position is bounded by
      # the iterations of the repetitions as if they were written out.
      #
      #: (bool backward) -> void
      def memoize(backward)
        locations = [] #: Array[memo_location]
        deps = [] #: Array[MemoLocations::dep]
        starts = {} #: Hash[Array[MemoLocations::dep], usize]
        keys = 0 #: u64
        linear = linear_constructs?
        @memoized.each do |insn, block|
          location = @memo_deps[block]
          raise 'a memo location without its dependencies' if location.nil?

          block_deps, look, captures = location
          n = MemoLocations.keys(block_deps, look, @ir.repeats)
          if n > MAX_MEMO_KEYS - keys
            linear = false
            next
          end

          keys += n
          linear = false if block_deps.any? { it[0] == Runtime::MEMO_DEP_GROUP }
          start = starts[block_deps] ||= add_deps(deps, block_deps)
          @ir.check_parts(locations.size + 2)
          Bytecode.put_operand(@insns, insn, Runtime.insn_memo_operand(Bytecode.code_at(@insns, insn)), locations.size)
          locations << [start, block_deps.size, look_end(look), captures]
        end
        linear = linear && locations.size == @num_places && keys <= @max_linear_keys
        @memoized.clear
        @memo_deps.clear
        @look_ends.clear
        @memo = [locations, deps, linear]
        @memo_backward = backward
      end

      #: (Runtime::prefilter_t prefilter, Automaton::nfa? nfa, bool nfa_too_large, Automaton::absences? absences) -> void
      def add_automata(prefilter, nfa, nfa_too_large, absences)
        @prefilter = prefilter
        @nfa = nfa
        @nfa_too_large = nfa_too_large
        @absences = absences
      end

      # The string of the table of bit 0 for `a` and bit 1 for `b`, or `nil` if
      # both may succeed from each.
      #
      #: (IR ir, Hash[peek_ways, usize] tables, FirstBytes::byte_set a, FirstBytes::byte_set b) -> u32?
      def self.peek_table_in(ir, tables, a, b)
        return nil if (a & b) == FirstBytes::ANYTHING

        tables[[a, b]] ||= ir.str(Runtime.peek_table(a, b))
      end

      private

      #: (Array[MemoLocations::dep] deps, Array[MemoLocations::dep] list) -> usize
      def add_deps(deps, list)
        start = deps.size
        list.each { deps << it }
        start
      end

      #: (u32? look) -> u32?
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

      # The head of a loop of `rotated` waits for the block that goes back to
      # it, so that each iteration goes on to the head with no jump.
      #
      #: () -> Array[usize]
      def layout
        order = [] #: Array[usize]
        placed = Array.new(@ir.blocks.size, false)
        rotated = @optimize ? rotated_loops : Array.new(@ir.blocks.size, nil)
        pending = [0] #: Array[usize]
        until pending.empty?
          block = pending.pop
          loop do
            break if placed[block]

            body = rotated[block]
            if body
              rotated[block] = nil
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
        rotated.clear
        order
      end

      # A memo location is the instruction of the head of a loop, which visits
      # the memo table, if the block begins with one, MEMO otherwise.
      #
      #: (usize block) -> void
      def emit_block(block)
        @block_starts[block] = @num_units
        ops = simplify(block)
        @location = @memo_places.key?(block) ? block : nil
        if @location
          @num_places += 1
          in_head = ops.empty? && loop_head?(block)
          emit(Runtime::OP_MEMO, Runtime::NO_MEMO, 0, 0) if !in_head && memo_location
        end
        ops.each { emit_op(it) }
        emit_term(@ir.blocks[block].term, block)
      end

      # A PEEK tells nothing if the matching after it fails from each byte it
      # fails at.
      #
      #: (usize block) -> Array[IR::op]
      def simplify(block)
        ops = @ir.blocks[block].ops
        first_bytes = @first_bytes
        return ops if first_bytes.nil?

        if ops.any?(IR::Peek) && !FirstBytes.backward?(@ir, block)
          after = first_bytes.after_ops(block)
          kept = [] #: Array[IR::op]
          ops.each_with_index do |op, i|
            kept << op unless op.is_a?(IR::Peek) && first_bytes.peek_bits(op.table).allbits?(after[i])
          end
          after.clear
          ops = kept
        end
        return ops unless adjacent_strs?(ops)

        joined = [] #: Array[IR::op]
        i = 0 #: usize
        while i < ops.size
          op = ops[i]
          run = i + 1
          run += 1 while run < ops.size && op.is_a?(IR::Str) && ops[run].is_a?(IR::Str)
          op = IR::Str.new(@ir.own_str(joined_strs(ops, i, run))) if run > i + 1
          joined << op
          i = run
        end
        joined
      end

      #: (Array[IR::op] ops) -> bool
      def adjacent_strs?(ops)
        i = 1 #: usize
        while i < ops.size
          return true if ops[i - 1].is_a?(IR::Str) && ops[i].is_a?(IR::Str)

          i += 1
        end
        false
      end

      #: (Array[IR::op] ops, usize first, usize last) -> String
      def joined_strs(ops, first, last)
        bytes = ''.b
        i = first
        while i < last
          op = ops[i]
          bytes << @ir.strs[op.str] if op.is_a?(IR::Str)
          i += 1
        end
        bytes
      end

      #: () -> void
      def emit_stubs
        i = 0 #: usize
        while i < @stubs.size
          block, targets, from, rest = @stubs[i]
          @stub_starts << @num_units
          choose(targets, from, rest, block)
          emit(Runtime::OP_JUMP, 0, 0, 0)
          label_operand(1, label(targets[from]))
          i += 1
        end
      end

      #: (IR::op op) -> void
      def emit_op(op)
        case op
        when IR::Str then emit(Runtime::OP_STR, op.str, 0, 0)
        when IR::CharSet then emit(Runtime::OP_SET, op.set, 0, 0)
        when IR::Any then emit(Runtime::OP_ANY, 0, 0, 0)
        when IR::AnyButNewline then emit(Runtime::OP_ANY_BUT_NEWLINE, 0, 0, 0)
        when IR::GraphemeCluster then emit(Runtime::OP_GRAPHEME_CLUSTER, op.mode, 0, 0)
        when IR::StrFold then emit(Runtime::OP_STR_FOLD, op.fold_str, op.fold, 0)
        when IR::StrBack then emit(Runtime::OP_STR_BACK, op.str, 0, 0)
        when IR::CharSetBack then emit(Runtime::OP_SET_BACK, op.set, 0, 0)
        when IR::AnyBack then emit(Runtime::OP_ANY_BACK, 0, 0, 0)
        when IR::AnyButNewlineBack then emit(Runtime::OP_ANY_BUT_NEWLINE_BACK, 0, 0, 0)
        when IR::StrFoldBack then emit(Runtime::OP_STR_FOLD_BACK, op.fold_str, op.fold, 0)
        when IR::GraphemeClusterBack then emit(Runtime::OP_GRAPHEME_CLUSTER_BACK, op.mode, 0, 0)
        when IR::Assert then emit(assertion_opcode(op.assertion), 0, 0, 0)
        when IR::Peek then emit(Runtime::OP_PEEK, op.table, 0, 0)
        when IR::WordBoundary then emit(Runtime::OP_WORD_BOUNDARY, op.set, 0, 0)
        when IR::NotWordBoundary then emit(Runtime::OP_NOT_WORD_BOUNDARY, op.set, 0, 0)
        when IR::GraphemeBoundary then emit(Runtime::OP_GRAPHEME_BOUNDARY, op.mode, 0, 0)
        when IR::NotGraphemeBoundary then emit(Runtime::OP_NOT_GRAPHEME_BOUNDARY, op.mode, 0, 0)
        when IR::CaptureBegin then emit(Runtime::OP_CAPTURE_BEGIN, op.group, 0, 0)
        when IR::CaptureEnd then emit(Runtime::OP_CAPTURE_END, op.group, 0, 0)
        when IR::CaptureEndBack then emit(Runtime::OP_CAPTURE_END_BACK, op.group, 0, 0)
        when IR::BackRef then emit(Runtime::OP_BACK_REF, op.groups, 0, 0)
        when IR::BackRefBack then emit(Runtime::OP_BACK_REF_BACK, op.groups, 0, 0)
        when IR::BackRefFold then emit(Runtime::OP_BACK_REF_FOLD, op.groups, op.fold, 0)
        when IR::BackRefFoldBack then emit(Runtime::OP_BACK_REF_FOLD_BACK, op.groups, op.fold, 0)
        when IR::BackRefLevel then emit(Runtime::OP_BACK_REF_LEVEL, op.groups, op.level, 0)
        when IR::BackRefLevelBack then emit(Runtime::OP_BACK_REF_LEVEL_BACK, op.groups, op.level, 0)
        when IR::BackRefLevelFold then emit(Runtime::OP_BACK_REF_LEVEL_FOLD, op.groups, op.fold, op.level)
        when IR::BackRefLevelFoldBack then emit(Runtime::OP_BACK_REF_LEVEL_FOLD_BACK, op.groups, op.fold, op.level)
        when IR::Keep then emit(Runtime::OP_KEEP, 0, 0, 0)
        when IR::RepeatInit then emit(Runtime::OP_REPEAT_INIT, op.repeat, 0, 0)
        when IR::AtomicBegin then emit(Runtime::OP_ATOMIC_BEGIN, op.atomic, 0, 0)
        when IR::AtomicEnd then emit(Runtime::OP_ATOMIC_END, op.atomic, 0, 0)
        when IR::LookBegin then emit(Runtime::OP_LOOK_BEGIN, op.look, 0, 0)
        when IR::LookEnd
          @look_ends[op.look] = @num_units
          emit(Runtime::OP_LOOK_END, op.look, 0, 0)
        when IR::ShortestMatchFrom then emit(Runtime::OP_SHORTEST_MATCH_FROM, op.shortest_match, 0, 0)
        when IR::BeforeShortestMatch then emit(Runtime::OP_BEFORE_SHORTEST_MATCH, op.shortest_match, 0, 0)
        end
      end

      #: (IR::assertion assertion) -> Runtime::opcode_t
      def assertion_opcode(assertion)
        case assertion
        when :begin_line then Runtime::OP_BEGIN_LINE
        when :end_line then Runtime::OP_END_LINE
        when :begin_string then Runtime::OP_BEGIN_STRING
        when :end_string then Runtime::OP_END_STRING
        when :end_string_loose then Runtime::OP_END_STRING_LOOSE
        when :end_previous_match then Runtime::OP_END_PREVIOUS_MATCH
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
          emit(op, operand, peek_str(peek_table(first_bytes[body], first_bytes[out])), Runtime::NO_MEMO)
          jump(out)
          return
        end

        case term
        when IR::Goto then jump(term.block)
        when IR::Split then split(term.blocks, block)
        when IR::Repeat
          memo_location
          emit(term.greedy ? Runtime::OP_REPEAT_GREEDY : Runtime::OP_REPEAT_RELUCTANT, term.repeat, Runtime::NO_MEMO, 0)
          @exit_labels[term.repeat] = label(term.exit)
          emit(Runtime::OP_LOOP_ENTER, term.repeat, 0, 0)
          raise 'the body of a repetition is not after its head' unless placed_next?(term.body)
        when IR::RepeatEnd
          emit(Runtime::OP_REPEAT_END, term.repeat, 0, 0)
          label_operand(2, label(term.head))
        when IR::NegLook
          emit(Runtime::OP_NEG_LOOK_BEGIN, term.look, 0, 0)
          label_operand(2, label(term.after))
          jump(term.body)
        when IR::NegLookEnd
          @look_ends[term.look] = @num_units
          emit(Runtime::OP_NEG_LOOK_END, term.look, 0, 0)
        when IR::IfSet
          emit(Runtime::OP_JUMP_IF_SET, term.group, 0, 0)
          label_operand(2, label(term.yes))
          jump(term.no)
        when IR::IfSetLevel
          emit(Runtime::OP_JUMP_IF_SET_LEVEL, term.group, term.level, 0)
          label_operand(3, label(term.yes))
          jump(term.no)
        when IR::Call
          emit(Runtime::OP_CALL, 0, 0, 0)
          label_operand(1, label(term.target))
          jump(term.after)
        when IR::Return then emit(Runtime::OP_RETURN, 0, 0, 0)
        when IR::ShortestMatch
          emit(Runtime::OP_SHORTEST_MATCH_BEGIN, term.shortest_match, 0, 0)
          label_operand(2, label(term.after))
          jump(term.body)
        when IR::ShortestMatchEnd then emit(Runtime::OP_SHORTEST_MATCH_END, term.shortest_match, 0, 0)
        when IR::Match then emit(Runtime::OP_MATCH, 0, 0, 0)
        when IR::Fail then emit(Runtime::OP_FAIL, 0, 0, 0)
        else raise 'a block without its terminator'
        end
      end

      #: (usize target) -> void
      def jump(target)
        to = @ir.through(target)
        return if placed_next?(target) || placed_next?(to)

        emit(Runtime::OP_JUMP, 0, 0, 0)
        label_operand(1, label(to))
      end

      #: (Array[usize] targets, usize block) -> void
      def split(targets, block)
        case targets.size
        when 0 then emit(Runtime::OP_FAIL, 0, 0, 0)
        when 1 then jump(targets[0])
        else
          rest = rest_bytes(targets, block)
          location = @location
          if !location.nil? && location == block && loop_peek?(targets)
            memo_location
            emit(Runtime::OP_LOOP_PEEK, peek_str(table(targets, 0, rest)), 0, Runtime::NO_MEMO)
            label_operand(2, label(@ir.through(targets[0])))
          else
            choose(targets, 0, rest, block)
            jump(targets[0])
          end
        end
      end

      # The stub of the branches after the next one shares `rest` and
      # `targets`, so that a choice takes the memory and the time of its branches.
      #
      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest, usize block) -> void
      def choose(targets, from, rest, block)
        target =
          targets.size - from == 2 ? label(@ir.through(targets[from + 1])) : stub(targets, from + 1, rest, block)
        table = table(targets, from, rest)
        if table.nil?
          emit(Runtime::OP_PUSH, 0, 0, 0)
          label_operand(1, target)
        else
          emit(Runtime::OP_SPLIT_PEEK, table, 0, 0)
          label_operand(2, target)
        end
      end

      # Empty where the choice is not by the byte at the position.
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

      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest) -> u32?
      def table(targets, from, rest)
        first_bytes = @first_bytes
        return nil if first_bytes.nil? || rest.empty?

        peek_table(first_bytes[targets[from]], rest[from + 1])
      end

      #: (FirstBytes::byte_set a, FirstBytes::byte_set b) -> u32?
      def peek_table(a, b) = Lowering.peek_table_in(@ir, @peek_tables, a, b)

      #: (u32? table) -> usize
      def peek_str(table)
        return table unless table.nil?

        cached = @all_ways
        return cached unless cached.nil?

        bytes = Array.new(Runtime::PEEK_SIZE, 3) #: Array[u8]
        all_ways = @ir.str(bytes.pack('C*'))
        @all_ways = all_ways
        all_ways
      end

      #: () -> Array[u32?]
      def rotated_loops
        loops = Array.new(@ir.blocks.size, nil) #: Array[u32?]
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

      #: (u32? region, usize outer) -> bool
      def in_region?(region, outer)
        current = region
        current = @ir.regions[current].parent until current.nil? || current == outer
        !current.nil? && current == outer
      end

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

          return [Runtime::OP_LOOP_SET, set, body, out]
        end
        return nil unless ops.size == 2 && ops[0].is_a?(IR::Any)

        second = ops[1]
        return nil unless second.is_a?(IR::BeforeShortestMatch)

        [Runtime::OP_LOOP_BEFORE_SHORTEST_MATCH, second.shortest_match, body, out]
      end

      #: (IR::op op) -> u32?
      def char_set_of(op)
        case op
        when IR::CharSet then op.set
        when IR::Any then any_set
        when IR::AnyButNewline then any_but_newline_set
        when IR::Str
          bytes = @ir.strs[op.str]
          char = C.scheme_next(C.encoding_t(@enc)[:scheme], bytes)
          @ir.set([char[:code]..char[:code]]) if char[:status] == C::CHAR_VALID && char[:len] == bytes.bytesize
        end
      end

      #: () -> usize
      def any_set
        cached = @any_set
        return cached unless cached.nil?

        set = @ir.set([0..CodeRanges::MAX_CODE])
        @any_set = set
        set
      end

      #: () -> usize
      def any_but_newline_set
        cached = @any_but_newline_set
        return cached unless cached.nil?

        set = @ir.set([0..(NEWLINE - 1), (NEWLINE + 1)..CodeRanges::MAX_CODE])
        @any_but_newline_set = set
        set
      end

      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest, usize block) -> label
      def stub(targets, from, rest, block)
        @stubs << [block, targets, from, rest]
        [:stub, @stubs.size - 1]
      end

      #: (usize block) -> bool
      def loop_head?(block)
        term = @ir.blocks[block].term
        !@char_loops[block].nil? || term.is_a?(IR::Repeat) || (term.is_a?(IR::Split) && loop_peek?(term.blocks))
      end

      #: (Array[usize] targets) -> bool
      def loop_peek?(targets)
        !@first_bytes.nil? && targets.size == 2 && !placed_next?(targets[0]) && placed_next?(targets[1])
      end

      # The next instruction is the memo location of the block laid out, if it
      # has one not placed yet and it is memoized.
      #
      #: () -> bool
      def memo_location # rubocop:disable Naming/PredicateMethod
        location = @location
        @location = nil
        return false if location.nil? || @memo_deps[location].nil?

        @memoized << [@num_units, location]
        true
      end

      #: (usize target) -> bool
      def placed_next?(target)
        successor = @next_block
        !successor.nil? && successor == target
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

      #: (Runtime::opcode_t op, u32 a, u32 b, u32 c) -> void
      def emit(op, a, b, c)
        units = Runtime.insn_units(op)
        @ir.check_parts(@num_units + units)
        units.times { @insns << { words: [0, 0] } }
        Bytecode.put_insn(@insns, @num_units, op, a, b, c)
        @last_insn = @num_units
        @num_units += units
      end

      #: (usize operand, label target) -> void
      def label_operand(operand, target)
        @fixups << [@last_insn, operand - 1, target]
      end

      #: (usize at, usize operand, usize pc) -> void
      def fix(at, operand, pc) = Bytecode.put_operand(@insns, at, operand, pc)
    end
  end
end
