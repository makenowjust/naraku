# frozen_string_literal: true

module Naraku
  class Compiler
    # Lowers the IR to a program of the virtual machine: lays out the blocks,
    # and assembles their operations and terminators into instructions.
    #
    # It is translated to C (kikyo/README.md), but the arguments of
    # `Naraku::Program.new` that `program_args` makes of its parts, which the
    # C makes the program of (`ink_program_of`).
    class Lowering # :nodoc:
      # @rbs!
      #   # The opcodes of the instructions of a program, in the order of
      #   # tools/lib/engine_insns.rb (those of `ink_opcode_t`).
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
      #   # An instruction: its opcode and its three operands (0 for those that
      #   # it does not have).
      #   %a{fields: op a b c}
      #   type insn = [opcode, u32, u32, u32]
      #
      #   # Where a label is: at the beginning of a block, or of a stub (see
      #   # `emit_stubs`).
      #   type label_kind = :block | :stub
      #
      #   # A label: the beginning of the block or of the stub `index`.
      #   %a{fields: kind index}
      #   type label = [label_kind, usize]
      #
      #   # An operand of an instruction that is a label, fixed when the label
      #   # is placed: the instruction, the operand (1 to 3), and the label.
      #   %a{fields: insn operand label}
      #   type fixup = [usize, usize, label]
      #
      #   # A stub of a choice: the block of the choice, its branches, those of
      #   # `targets` from `from`, and the first bytes of the branches of
      #   # `targets` from each one to the last (see `rest_bytes`).
      #   %a{fields: block targets from rest}
      #   type stub = [usize, Array[usize], usize, Array[FirstBytes::byte_set]]
      #
      #   # A greedy loop of a character (see `char_loops`): the instruction of
      #   # its head and its operand, its iteration, and its exit.
      #   %a{fields: op operand body exit}
      #   type char_loop = [opcode, usize, usize, usize]
      #
      #   # A memo location laid out and memoized: its instruction, and its
      #   # block.
      #   %a{fields: pc block}
      #   type memoized = [usize, usize]
      #
      #   # A memo location of the program (`ink_memo_location_t`): its
      #   # instruction, its first dependency, the number of its dependencies,
      #   # the instruction of the end of its lookaround (`nil` out of the
      #   # lookarounds), and whether its record has the groups set.
      #   %a{fields: pc dep_begin num_deps look_end captures}
      #   type memo_location = [usize, usize, usize, usize?, bool]
      #
      #   # The memo locations of the program, their dependencies in a row (a
      #   # list of them once for the locations that have it), and whether the
      #   # program is memoized so that `linear_time?` is true (see
      #   # `memoization`).
      #   %a{fields: locations deps linear}
      #   type memoization = [Array[memo_location], Array[MemoLocations::dep], bool]

      # The opcodes of the instructions, by their names (tools/lib/engine_insns.rb).
      #
      # @rbs skip
      OPCODES = Program::INSNS.each_with_index.to_h { |(name, _), op| [name, op] }.freeze

      # The kinds of the states of an NFA (`ink_nfa_op_t`), by their names.
      #
      # @rbs skip
      NFA_OPS = Program::NFA_OPS.each_with_index.to_h.freeze

      # The most keys of the memo locations of a program for each position
      # (`INK_MEMO_MAX_KEYS`).
      MAX_MEMO_KEYS = (1 << 32) - 1 #: u64

      # The default of the most keys of the memo locations for each position
      # of a program memoized so that `linear_time?` is true (a limit of
      # compiling, to be in `nk_pattern_limits_t` with the compiler in C): 64
      # bytes of the memo table for each byte of the string. A key is a bit
      # for each position (see `MemoLocations.keys`).
      DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR = 512 #: u64

      NEWLINE = 0x0A #: u32

      # @rbs @ir: IR
      # @rbs @optimize: bool
      # @rbs @max_linear_keys: u64
      # @rbs @max_nfa_size: usize
      # @rbs @memo_places: Hash[usize, bool]
      # @rbs @memo_deps: Array[MemoLocations::location?]
      # @rbs @memo_backward: bool
      # @rbs @memo: Array[memoized]
      # @rbs @places: usize
      # @rbs @location: usize?
      # @rbs @look_ends: Array[usize?]
      # @rbs @insns: Array[insn]
      # @rbs @fixups: Array[fixup]
      # @rbs @block_starts: Array[usize?]
      # @rbs @stub_starts: Array[usize]
      # @rbs @stubs: Array[stub]
      # @rbs @nfa_too_large: bool
      # @rbs @enc: Encoding
      # @rbs @first_bytes: FirstBytes?
      # @rbs @char_loops: Array[char_loop?]
      # @rbs @rotated: Array[usize?]
      # @rbs @layout: Array[usize]
      # @rbs @position: Array[usize?]
      # @rbs @prefilter: Prefilter::fields
      # @rbs @nfa: Automaton::nfa?
      # @rbs @absences: Automaton::absences?

      # With `optimize` false, each choice is pushed (no SPLIT_PEEK), and the
      # heads of the loops are before their bodies. `max_nfa_size` is the
      # limit of the size of the NFA (`max_nfa_size` of `nk_pattern_limits_t`),
      # and `max_linear_keys` the most keys of the memo locations for each
      # position of a program memoized so that `linear_time?` is true (see
      # `memoization`).
      #
      #: (IR ir, u64 max_linear_keys, usize max_nfa_size, bool optimize) -> void
      def initialize(ir, max_linear_keys, max_nfa_size, optimize)
        @ir = ir
        @optimize = optimize
        @max_linear_keys = max_linear_keys
        @max_nfa_size = max_nfa_size
        memo_locations = MemoLocations.new(ir)
        @memo_places = memo_locations.places
        locations = memo_locations.locations
        @memo_backward = memo_locations.backward?(locations)
        # The memo locations by their blocks (`MemoLocations#locations`).
        @memo_deps = Array.new(ir.blocks.size, nil)
        locations.each { |block, location| @memo_deps[block] = location }
        # The memo locations memoized; the number of the memo locations laid
        # out, memoized or not; and the block laid out while its memo location
        # is not placed (at the instruction of the head of a loop that begins
        # it).
        @memo = []
        @places = 0
        @location = nil
        # The instruction at the end of each lookaround.
        @look_ends = Array.new(ir.num_looks, nil)
        @insns = []
        # The operands of the instructions that are labels, fixed when the
        # blocks are placed.
        @fixups = []
        # The instructions where the blocks and the stubs begin.
        @block_starts = Array.new(ir.blocks.size, nil)
        @stub_starts = []
        @stubs = []
        @nfa_too_large = false
      end

      # Whether the program of the last `lower_program` has no NFA because it
      # would be larger than its limit (see `Automaton#too_large?`).
      #
      #: () -> bool
      def nfa_too_large? = @nfa_too_large

      # Whether the program of the last `lower_program` has an NFA.
      #
      #: () -> bool
      def nfa? = !@nfa.nil?

      # The prefilter that rules nothing out (see `Prefilter.of`).
      #
      #: () -> Prefilter::fields
      def no_prefilter
        [Program::PREFILTER_NONE, 0, 0, 0, 0, 0, 0, 0, 0, Program::PREFILTER_NO_BOUND]
      end

      # The arguments of `Naraku::Program.new` after the encoding, of the
      # program of the last `lower_program`, with its memo locations
      # `memoization` (of `memoization`).
      #
      # @rbs skip
      def program_args(memoization)
        insns = @insns.flat_map { |op, a, b, c| [OPCODES.fetch(op), a, b, c] }
        [insns, @ir.strs, @ir.fold_strs, @ir.folds, @ir.sets.map(&:flatten), @ir.group_lists, @ir.repeats.flatten,
         @ir.num_atomics, @ir.num_looks, @ir.num_shortest_matches, @ir.num_captures, memo(memoization), @prefilter,
         @nfa && encode_nfa(@nfa)]
      end

      # Lowers the IR for `enc` (`program_args` gives the parts as the
      # arguments of `Naraku::Program.new`): lays out the blocks, emits their
      # instructions and those of the stubs, fixes the labels, and makes the
      # prefilter, the NFA, and the automata of the absence operators.
      #
      #: (Encoding enc) -> void
      def lower_program(enc)
        @enc = enc
        @first_bytes = nil
        @first_bytes = FirstBytes.new(@ir, enc) if @optimize
        first_bytes = @first_bytes
        @char_loops = first_bytes.nil? ? Array.new(@ir.blocks.size, nil) : char_loops
        @rotated = @optimize ? rotated_loops : Array.new(@ir.blocks.size, nil)
        @layout = layout
        @position = Array.new(@ir.blocks.size, nil)
        @layout.each_with_index { |block, i| @position[block] = i }
        @layout.each { emit_block(it) }
        emit_stubs
        @fixups.each { |at, operand, target| fix(at, operand, start_of(target)) }
        @prefilter = first_bytes.nil? ? no_prefilter : Prefilter.of(@ir, enc, first_bytes)
        # The NFA may add sets to the IR.
        automaton = Automaton.new(@ir, enc, @max_nfa_size / Program::NFA_STATE_SIZE)
        @nfa = automaton.to_a
        @nfa_too_large = automaton.too_large?
        @absences = nil
        @absences = automaton.absences if @ir.num_shortest_matches.positive?
      end

      # The memo locations of `memoization` (of `memoization`) as
      # `Naraku::Program.new` takes them: `[locations, deps, linear, backward,
      # absences]`, with how the matching finds the nearest ends of the
      # shortest matches of the absence operators while it uses the memo table
      # (`Automaton#absences`, or nil for none). The locations beyond the most
      # keys of a program are not memoized.
      #
      # The compiler memoizes the program so that `linear_time?` is true if each
      # memo location (see `MemoLocations`) is memoized, and its keys depend on
      # the values of no groups (a bit of a group doubles the keys of the
      # location), the keys of all the locations are at most
      # `max_linear_memo_keys_per_char`, and the pattern has no call, absence
      # operator, back reference nor condition with a level (a condition without
      # one reads whether a group is set, a bit). A location skipped while the
      # iteration of a repetition began at the position is reached from a key of
      # the head of the repetition (after an iteration that was not empty) a
      # number of times bounded by the pattern: the empty iterations in a row
      # are.
      #
      # The limit is of the memory: the keys are the bits of a position in
      # the memo table. A dependency on the iterations left takes the bits of
      # the most iterations left, not a key for each number of the
      # iterations; but the matching may still reach such a key with more
      # left than its record once for each number, and go on from it. So the
      # time for each position is bounded by the numbers of the iterations of
      # the repetitions, as if they were written out, and not by the limit.
      #
      # @rbs skip
      def memo(memoization)
        locations, deps, linear = memoization
        [locations.flatten, deps.flatten, linear, @memo_backward, @absences && encode_absences(@absences)]
      end

      # The memo locations of the program, their dependencies, and whether it
      # is memoized so that `linear_time?` is true (see `memo`). The locations
      # of the same dependencies share them: many locations in the same
      # atomic groups, or in the same repetitions that count, have the same
      # long list, which the program has once.
      #
      #: () -> memoization
      def memoization
        locations = [] #: Array[memo_location]
        deps = [] #: Array[MemoLocations::dep]
        # Where each list of the dependencies begins in `deps`.
        starts = {} #: Hash[Array[MemoLocations::dep], usize]
        keys = 0 #: u64
        linear = linear_constructs?
        @memo.each do |pc, block|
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
          locations << [pc, start, block_deps.size, look_end(look), captures]
        end
        linear = linear && locations.size == @places && keys <= @max_linear_keys
        [locations, deps, linear]
      end

      private

      # Adds the dependencies `list` to `deps`, and returns where they begin.
      #
      #: (Array[MemoLocations::dep] deps, Array[MemoLocations::dep] list) -> usize
      def add_deps(deps, list)
        start = deps.size
        list.each { deps << it }
        start
      end

      # The NFA of `Automaton#to_a` as `Naraku::Program.new` takes it: the
      # states each `[op, arg, next, alt]` in a row, `op` the index of its kind
      # in `Program::NFA_OPS`.
      #
      # @rbs skip
      def encode_nfa(nfa)
        states, start, search_start, reverse_states, reverse_start, alphabet = nfa
        [encode_states(states), start, search_start, encode_states(reverse_states), reverse_start, alphabet]
      end

      # The automata of `Automaton#absences` as `Naraku::Program.new` takes
      # them: the flags and the starts of each absence operator in a row, and
      # the states as `encode_nfa` has them.
      #
      # @rbs skip
      def encode_absences(absences)
        flags_and_starts, forward_states, backward_states, alphabet = absences
        [flags_and_starts.flatten, encode_states(forward_states), encode_states(backward_states), alphabet]
      end

      # @rbs skip
      def encode_states(states) = states.flat_map { |op, arg, nxt, alt| [NFA_OPS.fetch(op), arg, nxt, alt] }

      # The instruction at the end of the lookaround `look` (`nil` for none).
      #
      #: (usize? look) -> usize?
      def look_end(look)
        return nil if look.nil?

        look_end = @look_ends[look]
        raise 'the end of a lookaround is not laid out' if look_end.nil?

        look_end
      end

      # Whether the pattern has no call, absence operator, back reference nor
      # condition with a level.
      #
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
      # block it goes to first (the first branch, the body of a repetition,
      # which must follow its head). The head of a loop of `@rotated` waits
      # for the block that goes back to it, so that each iteration goes on to
      # the head with no jump; the matching enters the loop with a jump to it.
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
            # A loop of a character is its head: its iteration is not placed.
            char_loop = @char_loops[block]
            successors = char_loop.nil? ? @ir.successors(@ir.blocks[block].term) : [char_loop.last]
            # The successors but the first, the last on top.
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
      # head of a loop that visits the memo table (LOOP_SET, LOOP_PEEK,
      # REPEAT_GREEDY or REPEAT_LAZY) if the block begins with one, MEMO
      # otherwise (if the location is memoized).
      #
      #: (usize block) -> void
      def emit_block(block)
        @block_starts[block] = @insns.size
        ops = simplify(block)
        @location = @memo_places.key?(block) ? block : nil
        if @location
          @places += 1
          in_head = ops.empty? && loop_head?(block)
          emit(:memo, 0, 0, 0) if !in_head && memo_location
        end
        ops.each { emit_op(it) }
        emit_term(@ir.blocks[block].term, block)
      end

      # The operations of `block`, with the optimizations without the PEEKs
      # that tell nothing (the matching after them fails from each byte they
      # fail at; not where the matching moves backward), and with the strings
      # next to each other made one.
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

      # The bytes of the strings of the operations of `ops` from `first`
      # before `last`, those of `Str`, one after another.
      #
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

      # The stubs of the choices of more than one branch, after the blocks:
      # each pushes a choice of the branches after its first, and goes to its
      # first.
      #
      #: () -> void
      def emit_stubs
        i = 0 #: usize
        while i < @stubs.size
          block, targets, from, rest = @stubs[i]
          @stub_starts << @insns.size
          choose(targets, from, rest, block)
          emit(:jump, 0, 0, 0)
          label_operand(1, label(targets[from]))
          i += 1
        end
      end

      # An operation is the instruction of its kind with its fields, but an
      # assertion, which is the instruction of the assertion.
      #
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
          @look_ends[op.look] = @insns.size
          emit(:look_end, op.look, 0, 0)
        when IR::ShortestMatchFrom then emit(:shortest_match_from, op.shortest_match, 0, 0)
        when IR::BeforeShortestMatch then emit(:before_shortest_match, op.shortest_match, 0, 0)
        end
      end

      # The instruction of an assertion.
      #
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
          emit(op, operand, peek_str(peek_table(first_bytes[body], first_bytes[out])), 0)
          jump(out, block)
          return
        end

        case term
        when IR::Goto then jump(term.block, block)
        when IR::Split then split(term.blocks, block)
        when IR::Repeat
          memo_location
          emit(term.greedy ? :repeat_greedy : :repeat_lazy, term.repeat, 0, 0)
          label_operand(2, label(term.exit))
          emit(:loop_enter, term.repeat, 0, 0)
          raise 'the body of a repetition is not after its head' unless placed_next?(block, term.body)
        when IR::RepeatEnd
          emit(:repeat_end, term.repeat, 0, 0)
          label_operand(2, label(term.head))
          label_operand(3, label(term.exit))
        when IR::NegLook
          emit(:neg_look_begin, term.look, 0, 0)
          label_operand(2, label(term.after))
          jump(term.body, block)
        when IR::NegLookEnd
          @look_ends[term.look] = @insns.size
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
          # The call returns to the next instruction.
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

      # Moves to `target`, by nothing if it is the next block (or the block
      # where the matching from it goes on, `IR#through`).
      #
      #: (usize target, usize block) -> void
      def jump(target, block)
        to = @ir.through(target)
        return if placed_next?(block, target) || placed_next?(block, to)

        emit(:jump, 0, 0, 0)
        label_operand(1, label(to))
      end

      # The branches in the order of the priority: pushes a choice of the next
      # branches and goes to the first one. A choice of more than one branch
      # is a stub at the end, which pushes the rest in turn. Two branches
      # whose second one is the next block (the head of a loop after its
      # body) are LOOP_PEEK, at the memo location of `block`.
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
            emit(:loop_peek, peek_str(table(targets, 0, rest)), 0, 0)
            label_operand(2, label(@ir.through(targets[0])))
          else
            choose(targets, 0, rest, block)
            jump(targets[0], block)
          end
        end
      end

      # The choice of the branches of `targets` after the one at `from` (the
      # next instruction goes to the one at `from`): pushed, or by the byte at
      # the position (SPLIT_PEEK) if the first bytes of the branches tell more
      # than that both may succeed. `rest` are the first bytes of the branches
      # from each one to the last (`rest_bytes`), which the stub of the
      # branches after the next one shares, as it shares `targets`: a choice
      # takes the memory and the time of its branches.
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

      # The first bytes of the branches `targets` of the terminator of `block`
      # from each one to the last, and none after the last; none at all
      # (an empty array) where the choice is not by the byte at the position
      # (without the first bytes, or where the matching moves backward).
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

      # The table of the choice of the branch of `targets` at `from` and those
      # after it (with their first bytes from each one to the last, `rest`),
      # if it tells more than that both may succeed; none for no `rest`.
      #
      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest) -> String?
      def table(targets, from, rest)
        first_bytes = @first_bytes
        return nil if first_bytes.nil? || rest.empty?

        peek_table(first_bytes[targets[from]], rest[from + 1])
      end

      # The table of SPLIT_PEEK (`INK_PEEK_SIZE` bytes) of a branch whose first
      # bytes are `a` (bit 0) and of the others, whose first bytes are `b`
      # (bit 1), or `nil` if both may succeed from each.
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

      # The string of the table of a choice `table`, or of the table where
      # each branch may succeed from each byte for none.
      #
      #: (String? table) -> usize
      def peek_str(table)
        return @ir.str(table) unless table.nil?

        all_ways = Array.new(257, 3) #: Array[u8]
        @ir.str(all_ways.pack('C*'))
      end

      # The heads of the loops (but the loops of a character) that are laid
      # out after their bodies, by the blocks: the first block of the body.
      # The body is the branch of the head whose blocks are in the loop.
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
      # moves backward, by the blocks (see `char_loop`). A loop whose
      # iteration reads one character of a set is LOOP_SET of the set; the
      # loop of the ranges of an absence operator, whose iteration reads a
      # character before the end of the shortest match, is
      # LOOP_BEFORE_SHORTEST_MATCH of the shortest match. Each runs again from
      # itself, so the head has no operations.
      #
      # The other loops of a character are not: the lazy ones, those whose
      # iteration has another operation (a capture, an assertion), the
      # counted repetitions, and the optional iterations of a small upper
      # bound, which are choices one in another.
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

      # The loop whose iteration `body` has the operations `ops`, and whose
      # exit is `out`, if it is a loop of a character.
      #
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

      # The set of the characters that an operation reads, if it reads one
      # character, or `nil`.
      #
      #: (IR::op op) -> usize?
      def char_set_of(op)
        case op
        when IR::CharSet then op.set
        when IR::Any then @ir.set([[0, CodeRanges::MAX_CODE]])
        when IR::AnyButNewline then @ir.set([[0, NEWLINE - 1], [NEWLINE + 1, CodeRanges::MAX_CODE]])
        when IR::Str
          bytes = @ir.strs[op.str]
          status, len, code, = @enc.next_char(bytes, 0)
          @ir.set([[code, code]]) if status == :valid && len == bytes.bytesize
        end
      end

      # A stub of the choice of the branches of `targets` from `from`, of the
      # terminator of `block` (with the first bytes `rest` of `choose`).
      #
      #: (Array[usize] targets, usize from, Array[FirstBytes::byte_set] rest, usize block) -> label
      def stub(targets, from, rest, block)
        @stubs << [block, targets, from, rest]
        [:stub, @stubs.size - 1]
      end

      # Whether the first instruction of the terminator of `block` is that of
      # the head of a loop, which visits the memo table: LOOP_SET,
      # REPEAT_GREEDY, REPEAT_LAZY or LOOP_PEEK.
      #
      #: (usize block) -> bool
      def loop_head?(block)
        term = @ir.blocks[block].term
        !@char_loops[block].nil? || term.is_a?(IR::Repeat) || (term.is_a?(IR::Split) && loop_peek?(block, term.blocks))
      end

      # Whether the choice of `targets` of the terminator of `block` may be
      # LOOP_PEEK: two branches, whose second one is the next block.
      #
      #: (usize block, Array[usize] targets) -> bool
      def loop_peek?(block, targets)
        @optimize && targets.size == 2 && !placed_next?(block, targets[0]) && placed_next?(block, targets[1])
      end

      # The next instruction is the memo location of the block laid out, if
      # it has one not placed yet, and it is memoized (whether it is).
      #
      #: () -> bool
      def memo_location # rubocop:disable Naming/PredicateMethod
        location = @location
        @location = nil
        return false if location.nil? || @memo_deps[location].nil?

        @memo << [@insns.size, location]
        true
      end

      # Whether `target` comes right after `block` in the layout.
      #
      #: (usize block, usize target) -> bool
      def placed_next?(block, target)
        position = @position[block]
        raise 'the block is not laid out' if position.nil?

        position + 1 < @layout.size && @layout[position + 1] == target
      end

      #: (usize block) -> label
      def label(block) = [:block, block]

      # The instruction where the label `target` is.
      #
      #: (label target) -> usize
      def start_of(target)
        kind, index = target
        return @stub_starts[index] if kind == :stub

        start = @block_starts[index]
        raise 'a label of a block that is not laid out' if start.nil?

        start
      end

      # Emits the instruction `op` with the operands `a`, `b` and `c` (0 for
      # those that it does not have).
      #
      #: (opcode op, u32 a, u32 b, u32 c) -> void
      def emit(op, a, b, c)
        @insns << [op, a, b, c]
      end

      # The operand `operand` (1 to 3) of the last instruction is the label
      # `target`, fixed when it is placed (`fix`).
      #
      #: (usize operand, label target) -> void
      def label_operand(operand, target)
        @fixups << [@insns.size - 1, operand, target]
      end

      # Sets the operand `operand` (1 to 3) of the instruction `at` to `pc`.
      #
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
