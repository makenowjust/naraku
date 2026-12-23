# frozen_string_literal: true

module Naraku
  class Compiler
    # The NFA of a pattern for the matchings that do not backtrack, and its
    # reverse NFA. A counted repetition is expanded into copies of its
    # contents, and an optional iteration that is checked for being empty is
    # marked by LOOP_ENTER and LOOP_END, which `unfold_loops` removes.
    # @nodoc
    class Automaton # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   # GOTO, LOOP_ENTER and LOOP_END are only while the automaton is made.
      #   type op = :code | :set | :split | :begin_line | :end_line | :begin_string | :end_string | :end_string_loose
      #           | :end_previous_match | :word_boundary | :not_word_boundary | :peek | :save | :match | :fail | :goto
      #           | :loop_enter | :loop_end
      #
      #   # The argument of SPLIT is `READING_LOOP` at the head of a loop whose
      #   # iterations read, and 0 otherwise.
      #   # @kikyo fields: op arg next alt
      #   type state = [op, usize, usize, usize]
      #
      #   # @kikyo fields: folded_len code
      #   type fold_way = [usize, u32]
      #
      #   # @kikyo fields: states root
      #   type rooted = [Array[state], usize]
      #
      #   # @kikyo fields: states start unanchored_start reverse_states reverse_start reverse_unanchored_start alphabet
      #   type nfa = [Array[Runtime::nfa_state_t], u32, u32, Array[Runtime::nfa_state_t], u32, u32, Alphabet::classes?]
      #
      #   # `reverse` finds where the matches of X that end at the nearest end
      #   # begin.
      #   # @kikyo fields: flags unanchored reverse
      #   type absence = [Runtime::absence_flag_t, u32, u32]
      #
      #   # @kikyo fields: absences forward_states backward_states alphabet
      #   type absences = [Array[absence], Array[Runtime::nfa_state_t], Array[Runtime::nfa_state_t], Alphabet::classes?]
      #
      #   # @kikyo fields: unanchored reversed
      #   type absence_automata = [rooted, rooted]
      #
      #   # The iterations of the counted repetitions around a block, 0 for
      #   # none; `depth` is that of the repetitions that check their
      #   # iterations in it. `next_head` is the head after them, unless the
      #   # count stays at the lower bound, and `body_state` the state of
      #   # `body` in them.
      #   # @kikyo fields: parent repeat count depth exit_state body next_head body_state
      #   type context = [usize, usize, usize, usize, usize, usize, u32?, u32?]
      #
      #   # @kikyo fields: block ctx
      #   type block_key = [usize, usize]
      #
      #   # @kikyo fields: repeat ctx count
      #   type head_key = [usize, usize, usize]
      #
      #   # @kikyo fields: at block ctx
      #   type pending_block = [usize, usize, usize]
      #
      #   # @kikyo fields: state fresh
      #   type copy_key = [usize, u32]
      #
      #   # @kikyo fields: state fresh at
      #   type pending_copy = [usize, u32?, u32]
      #
      #   # @kikyo fields: starts preds
      #   type predecessors = [Array[usize], Array[usize]]

      NEWLINE = 0x0A #: u32

      # Whatever the limit, the indices of the states and of the two states of
      # the unanchored start after them are of `u32`.
      MAX_STATES = 0x7FFF_FFFF #: usize

      READING_LOOP = 1 #: usize

      class Unsupported < StandardError; end

      class TooLarge < Unsupported; end

      # @rbs @ir: IR
      # @rbs @enc: C::Encoding
      # @rbs @encoding_cache: C::EncodingCache
      # @rbs @max_states: usize
      # @rbs @too_large: bool
      # @rbs @absence: u32?
      # @rbs @backward: bool
      # @rbs @states: Array[state]
      # @rbs @skipped_states: usize
      # @rbs @block_states: Hash[block_key, usize]
      # @rbs @head_states: Hash[head_key, usize]
      # @rbs @pending_blocks: Array[pending_block]
      # @rbs @contexts: Array[context]
      # @rbs @reading_contexts: Array[bool]
      # @rbs @loop_heads: Array[usize]
      # @rbs @loop_contexts: Array[usize]
      # @rbs @loop_entries: Array[bool]
      # @rbs @repeat_regions: Array[u32?]
      # @rbs @copies: Hash[copy_key, u32]
      # @rbs @plain_copies: Array[u32?]
      # @rbs @pending_copies: Array[pending_copy]
      # @rbs @copied: Array[state]
      # @rbs @visits: Array[usize]
      # @rbs @decoded: Array[Array[u32]?]
      # @rbs @visit: usize
      # @rbs @any_set: usize?
      # @rbs @any_but_newline_set: usize?
      # @rbs @zero_set: usize?

      #: (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, usize max_states) -> void
      def initialize(ir, enc, encoding_cache, max_states)
        @ir = ir
        @enc = enc
        @encoding_cache = encoding_cache
        @max_states = [max_states, MAX_STATES].min
        @too_large = false
        # The shortest match whose contents are made, `nil` for the pattern.
        @absence = nil
        @backward = false
        @visits = Array.new(ir.blocks.size, 0)
        @visit = 0
        @skipped_states = 0
        @decoded = Array.new(ir.strs.size, nil)
        @any_set = nil
        @any_but_newline_set = nil
        @zero_set = nil
      end

      # The reverse NFA has no states if the pattern has `\G` or it would be too
      # large; the alphabet is nil if it would have too many classes.
      #
      #: () -> nfa?
      def to_a
        check_constructions(0)
        states, start = forward(0)
        states, start = unfold_loops(states, start)
        incoming = predecessors(states)
        marks = unbounded_before_match(states, incoming)
        reverse_states, reverse_start = reverse_of(states, start, incoming)
        unanchored_start = add_unanchored_start(states, start)
        reverse_unanchored_start = reverse_states.empty? ? reverse_start : add_unanchored_start(reverse_states, reverse_start)
        nfa = nfa_states(states, marks)
        alphabet = Alphabet.of(@ir, nfa, @enc, @encoding_cache)
        [nfa, start, unanchored_start, nfa_states(reverse_states, []), reverse_start, reverse_unanchored_start, alphabet]
      rescue TooLarge
        @too_large = true
        nil
      rescue Unsupported
        nil
      end

      #: () -> bool
      def too_large? = @too_large

      # The automata of the contents X of the absence operators, by which the
      # DFAs find the nearest end of a shortest match; the alphabet is nil if
      # none has them.
      #
      #: () -> absences
      def absences
        forward_states = [] #: Array[state]
        backward_states = [] #: Array[state]
        absences = [] #: Array[absence]
        successors = @ir.blocks.map { @ir.successors(it.term) }
        @ir.shortest_match_contents.each_with_index do |(entry, backward), index|
          flags = (backward ? Runtime::ABSENCE_BACKWARD : 0) | (reusable?(entry, index, successors) ? Runtime::ABSENCE_REUSABLE : 0) #: Runtime::absence_flag_t
          automata = absence_automata(entry, index, backward, @max_states - forward_states.size - backward_states.size)
          unless automata
            absences << [flags, 0, 0]
            next
          end

          unanchored, reversed = automata
          unanchored_start = append(backward ? backward_states : forward_states, unanchored)
          reverse_start = append(backward ? forward_states : backward_states, reversed)
          absences << [flags | Runtime::ABSENCE_DFA, unanchored_start, reverse_start]
        end
        forward = nfa_states(forward_states, [])
        backward = nfa_states(backward_states, [])
        alphabet = nil #: Alphabet::classes?
        alphabet = Alphabet.of(@ir, forward + backward, @enc, @encoding_cache) unless forward.empty?
        unless alphabet
          absences.each_with_index do |(flags, _, _), i|
            absences[i] = [flags & (Runtime::ABSENCE_BACKWARD | Runtime::ABSENCE_REUSABLE), 0, 0]
          end
          forward = []
          backward = []
        end
        [absences, forward, backward, alphabet]
      end

      private

      # Whether the nearest end of the shortest match `index` depends only on
      # the position.
      #
      #: (usize entry, usize index, Array[Array[usize]] successors) -> bool
      def reusable?(entry, index, successors)
        visit = new_visit
        @visits[entry] = visit
        pending = [entry] #: Array[usize]
        until pending.empty?
          i = pending.pop
          block = @ir.blocks[i]
          return false if block.ops.any? { reads_groups_or_start?(it) }

          term = block.term
          return false if term.is_a?(IR::IfSet) || term.is_a?(IR::IfSetLevel) || term.is_a?(IR::Call)
          next if term.is_a?(IR::ShortestMatchEnd) && term.shortest_match == index

          successors[i].each do |s|
            pending << s unless @visits[s] == visit
            @visits[s] = visit
          end
        end
        true
      end

      #: () -> usize
      def new_visit
        @visit += 1
        @visit
      end

      #: (IR::op op) -> bool
      def reads_groups_or_start?(op)
        case op
        when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack, IR::BackRefLevel, IR::BackRefLevelBack,
             IR::BackRefLevelFold, IR::BackRefLevelFoldBack
          true
        when IR::Assert then op.assertion == :end_previous_match
        else false
        end
      end

      #: (usize entry, usize index, bool backward, usize room) -> absence_automata?
      def absence_automata(entry, index, backward, room)
        max_states = @max_states
        @absence = index
        @backward = backward
        @max_states = room
        automata = contents_automata(entry, room)
        @absence = nil
        @backward = false
        @max_states = max_states
        automata
      end

      #: (usize entry, usize room) -> absence_automata?
      def contents_automata(entry, room)
        check_constructions(entry)
        states, start = forward(entry)
        states, start = unfold_loops(states, start)
        raise Unsupported, 'the end of the previous match' if states.any? { it[0] == :end_previous_match }

        reversed = reverse(states, start, predecessors(states))
        any = any_set
        unanchored = states.size
        states << [:split, 0, start, unanchored + 1]
        states << [:set, any, unanchored, 0]
        raise TooLarge if states.size + reversed[0].size > room

        [[states, unanchored], reversed]
      rescue Unsupported
        nil
      end

      #: (Array[state] all, rooted automaton) -> usize
      def append(all, automaton)
        states, root = automaton
        offset = all.size
        states.each do |op, arg, nxt, alt|
          count = successor_count(op)
          all << [op, arg, count.zero? ? 0 : nxt + offset, count == 2 ? alt + offset : 0]
        end
        root + offset
      end

      # Raises `Unsupported` before the states are made, so that such a
      # pattern is not taken as too large.
      #
      #: (usize entry) -> void
      def check_constructions(entry)
        visit = new_visit
        queue = [entry] #: Array[usize]
        done = 0 #: usize
        while done < queue.size
          block = queue[done]
          done += 1
          next if @visits[block] == visit

          @visits[block] = visit
          @ir.blocks[block].ops.each { raise Unsupported, 'an operation that the NFA does not have' unless supported?(it) }
          term = @ir.blocks[block].term
          next if absence_end?(term)

          case term
          when IR::Goto then queue << term.block
          when IR::Split then term.blocks.each { queue << it }
          when IR::Repeat
            repeat = term.repeat
            raise Unsupported, 'a repetition that sets a group' if @ir.repeats[repeat][2] && @ir.repeat_sets_groups[repeat]

            queue << term.body
            queue << term.exit
          when IR::RepeatEnd
            queue << term.head
            queue << term.exit
          when IR::Match, IR::Fail then next
          else raise Unsupported, 'a terminator that the NFA does not have'
          end
        end
      end

      # The automaton of the contents read backward reads the string backward.
      #
      #: (IR::op op) -> bool
      def supported?(op)
        case op
        when IR::Str, IR::CharSet, IR::Any, IR::AnyButNewline, IR::StrFold, IR::CaptureEnd then !@backward
        when IR::StrBack, IR::CharSetBack, IR::AnyBack, IR::AnyButNewlineBack, IR::CaptureEndBack then @backward
        when IR::Assert, IR::Peek, IR::WordBoundary, IR::NotWordBoundary, IR::CaptureBegin, IR::Keep, IR::RepeatInit then true
        else false
        end
      end

      #: (Array[state] states, usize start, predecessors incoming) -> rooted
      def reverse_of(states, start, incoming)
        return [[], 0] if states.any? { it[0] == :end_previous_match }

        reverse(states, start, incoming)
      rescue Unsupported
        [[], 0]
      end

      #: (Array[state] states, usize start) -> usize
      def add_unanchored_start(states, start)
        unanchored_start = states.size
        states << [:split, 0, start, unanchored_start + 1]
        states << [:set, any_set, unanchored_start, 0]
        unanchored_start
      end

      # The argument of SPLIT is its other state. `marks` flags the first
      # states.
      #
      #: (Array[state] states, Array[bool] marks) -> Array[Runtime::nfa_state_t]
      def nfa_states(states, marks)
        out = Intrinsics.array_with_capacity(states.size) #: Array[Runtime::nfa_state_t]
        states.each_with_index do |(op, arg, nxt, alt), i|
          value = nfa_op(op) #: u32
          value |= Runtime::NFA_UNBOUNDED_BEFORE_MATCH if i < marks.size && marks[i]
          out << { op: value, arg: op == :split ? alt : arg, next: nxt }
        end
        out
      end

      # The states from which the next match may be unboundedly far: those
      # that go, through no state that goes to MATCH by SPLIT and SAVE alone,
      # to the head of a loop whose iterations read and whose exit is not such
      # a state. Empty if there are none.
      #
      #: (Array[state] states, predecessors incoming) -> Array[bool]
      def unbounded_before_match(states, incoming)
        marks = [] #: Array[bool]
        return marks unless states.any? { it[0] == :split && it[1] == READING_LOOP }

        starts, preds = incoming
        sure = Array.new(states.size, false)
        pending = [] #: Array[usize]
        states.each_with_index do |(op, _, _, _), i|
          next unless op == :match

          sure[i] = true
          pending << i
        end
        until pending.empty?
          y = pending.pop
          k = starts[y]
          while k < starts[y + 1]
            x = preds[k]
            k += 1
            op = states[x][0]
            next if sure[x] || (op != :split && op != :save)

            sure[x] = true
            pending << x
          end
        end
        marks = Array.new(states.size, false)
        states.each_with_index do |(op, arg, _, _), i|
          next unless op == :split && arg == READING_LOOP && !sure[i]

          marks[i] = true
          pending << i
        end
        until pending.empty?
          y = pending.pop
          k = starts[y]
          while k < starts[y + 1]
            x = preds[k]
            k += 1
            next if marks[x] || sure[x]

            marks[x] = true
            pending << x
          end
        end
        marks
      end

      #: (op op) -> Runtime::nfa_op_t
      def nfa_op(op)
        case op
        when :code then Runtime::NFA_CODE
        when :set then Runtime::NFA_SET
        when :split then Runtime::NFA_SPLIT
        when :begin_line then Runtime::NFA_BEGIN_LINE
        when :end_line then Runtime::NFA_END_LINE
        when :begin_string then Runtime::NFA_BEGIN_STRING
        when :end_string then Runtime::NFA_END_STRING
        when :end_string_loose then Runtime::NFA_END_STRING_LOOSE
        when :end_previous_match then Runtime::NFA_END_PREVIOUS_MATCH
        when :word_boundary then Runtime::NFA_WORD_BOUNDARY
        when :not_word_boundary then Runtime::NFA_NOT_WORD_BOUNDARY
        when :peek then Runtime::NFA_PEEK
        when :save then Runtime::NFA_SAVE
        when :match then Runtime::NFA_MATCH
        when :fail then Runtime::NFA_FAIL
        else raise 'a state that the NFA does not have'
        end
      end

      #: (IR::term? term) -> bool
      def absence_end?(term)
        absence = @absence
        !absence.nil? && term.is_a?(IR::ShortestMatchEnd) && term.shortest_match == absence
      end

      # The contents read backward are made from their last characters.
      #
      #: (usize entry) -> rooted
      def forward(entry)
        @states = []
        @skipped_states = 0
        @block_states = {}
        @head_states = {}
        @pending_blocks = []
        @contexts = [[0, 0, 0, 0, 0, 0, nil, nil]]
        @reading_contexts = [false]
        @loop_heads = []
        @loop_contexts = []
        @loop_entries = Array.new(@ir.blocks.size, false)
        @repeat_regions = Array.new(@ir.repeats.size, nil)
        @ir.regions.each_with_index do |region, i|
          kind = region.kind
          @repeat_regions[kind.repeat] = i if kind.is_a?(IR::RepeatRegion)
          @loop_entries[region.entry] = true if kind.is_a?(IR::LoopRegion)
        end
        start = block_state(entry, 0)
        done = 0 #: usize
        while done < @pending_blocks.size
          at, block, ctx = @pending_blocks[done]
          done += 1
          @states[at][2] = emit_block(block, ctx)
        end
        mark_reading_loops
        rooted = compact(@states, start)
        @skipped_states = 0
        @states.clear
        @block_states.clear
        @head_states.clear
        @pending_blocks.clear
        @contexts.clear
        @reading_contexts.clear
        @loop_heads.clear
        @loop_contexts.clear
        @loop_entries.clear
        @repeat_regions.clear
        rooted
      end

      #: () -> void
      def mark_reading_loops
        c = @contexts.size
        while c > 1
          c -= 1
          @reading_contexts[@contexts[c][0]] = true if @reading_contexts[c]
        end
        @loop_heads.each_with_index do |head, i|
          @states[head][1] = READING_LOOP if @reading_contexts[@loop_contexts[i]]
        end
      end

      #: (op op, usize arg, usize nxt, usize alt) -> usize
      def new_state(op, arg, nxt, alt)
        raise TooLarge if @states.size + @skipped_states >= @max_states

        @states << [op, arg, nxt, alt]
        @states.size - 1
      end

      #: (usize block, usize ctx) -> usize
      def block_state(block, ctx)
        inner = within(ctx, block)
        return @block_states[[block, inner]] ||= new_block_state(block, inner) if inner.zero? || @contexts[inner][5] != block

        cached = @contexts[inner][7]
        return cached if cached

        at = new_block_state(block, inner)
        @contexts[inner][7] = at
        at
      end

      #: (usize block, usize ctx) -> usize
      def new_block_state(block, ctx)
        at = new_state(:goto, 0, 0, 0)
        @pending_blocks << [at, block, ctx]
        at
      end

      # The context restricted to the repetitions whose regions have the
      # block, which are the first ones of the context.
      #
      #: (usize ctx, usize block) -> usize
      def within(ctx, block)
        region = @ir.blocks[block].region
        ctx = @contexts[ctx][0] while ctx != 0 && !inside?(region, repeat_region(@contexts[ctx][1]))
        ctx
      end

      #: (usize repeat) -> usize
      def repeat_region(repeat)
        region = @repeat_regions[repeat]
        raise 'a counted repetition without its region' if region.nil?

        region
      end

      # A region is made after those around it.
      #
      #: (u32? region, usize outer) -> bool
      def inside?(region, outer)
        while region
          return region == outer if region <= outer

          region = @ir.regions[region].parent
        end
        false
      end

      #: (usize block, usize ctx) -> usize
      def emit_block(block, ctx)
        ops = @ir.blocks[block].ops
        nxt = emit_term(block, ctx)
        # The body of a loop that counts nothing does not match the empty
        # string.
        @states[nxt][1] = READING_LOOP if @loop_entries[block] && @states[nxt][0] == :split
        first = @states.size
        ops.size.times { nxt = emit_op(ops[ops.size - 1 - it], nxt) }
        i = first
        while i < @states.size && !@reading_contexts[ctx]
          case @states[i][0]
          when :code, :set then @reading_contexts[ctx] = true
          end
          i += 1
        end
        nxt
      end

      #: (IR::op op, usize nxt) -> usize
      def emit_op(op, nxt)
        case op
        when IR::Str
          codes = str_codes(op.str)
          codes.size.times { nxt = new_state(:code, codes[codes.size - 1 - it], nxt, 0) }
          nxt
        when IR::StrBack
          codes = str_codes(op.str)
          codes.each { nxt = new_state(:code, it, nxt, 0) }
          nxt
        when IR::CharSet, IR::CharSetBack then new_state(:set, op.set, nxt, 0)
        when IR::Any, IR::AnyBack then new_state(:set, any_set, nxt, 0)
        when IR::AnyButNewline, IR::AnyButNewlineBack then new_state(:set, any_but_newline_set, nxt, 0)
        when IR::StrFold then emit_fold(op.fold_str, op.fold, nxt)
        when IR::Assert then new_state(assertion_op(op.assertion), 0, nxt, 0)
        when IR::Peek then new_state(:peek, op.table, nxt, 0)
        when IR::WordBoundary then new_state(:word_boundary, op.set, nxt, 0)
        when IR::NotWordBoundary then new_state(:not_word_boundary, op.set, nxt, 0)
        when IR::CaptureBegin then new_state(:save, 2 * op.group, nxt, 0)
        when IR::CaptureEnd, IR::CaptureEndBack then new_state(:save, (2 * op.group) + 1, nxt, 0)
        when IR::Keep then new_state(:save, 0, nxt, 0)
        when IR::RepeatInit then nxt
        else raise Unsupported, 'an operation that the NFA does not have'
        end
      end

      # A Hash of the subset would not have the entries of all the assertions.
      #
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

      #: () -> usize
      def zero_set
        cached = @zero_set
        return cached unless cached.nil?

        set = @ir.set([0..0])
        @zero_set = set
        set
      end

      #: (IR::assertion assertion) -> op
      def assertion_op(assertion)
        case assertion # rubocop:disable Style/HashLikeCase
        when :begin_line then :begin_line
        when :end_line then :end_line
        when :begin_string then :begin_string
        when :end_string then :end_string
        when :end_string_loose then :end_string_loose
        when :end_previous_match then :end_previous_match
        end
      end

      #: (usize str) -> Array[u32]
      def str_codes(str)
        return decode(@ir.strs[str]) if str >= @decoded.size

        cached = @decoded[str]
        return cached if cached

        codes = decode(@ir.strs[str])
        @decoded[str] = codes
        codes
      end

      #: (String bytes) -> Array[u32]
      def decode(bytes)
        codes = [] #: Array[u32]
        offset = 0 #: usize
        while offset < bytes.bytesize
          char = C.scheme_next(C.encoding_t(@enc)[:scheme], bytes.byteslice(offset, bytes.bytesize - offset))
          raise Unsupported, 'an invalid string' unless char[:status] == C::CHAR_VALID

          codes << char[:code]
          offset += char[:len]
        end
        codes
      end

      # The characters whose case foldings, joined, are the codes of a string.
      #
      #: (usize fold_str, usize fold, usize nxt) -> usize
      def emit_fold(fold_str, fold, nxt)
        codes = @ir.fold_strs[fold_str]
        charset_mode, case_fold = @ir.case_fold_of(fold)
        at = Array.new(codes.size + 1, nil) #: Array[u32?]
        at[codes.size] = nxt
        codes.size.times do |k|
          i = codes.size - 1 - k
          ways = [] #: Array[fold_way]
          unfolded = C.encoding_unfold_prefixes(@enc, charset_mode, case_fold, codes[i, C::MAX_FOLD_LEN])
          unfolded.each { ways << [it[:folded_len], it[:code]] } # rubocop:disable Style/MapIntoArray
          folded = C.encoding_fold(@enc, charset_mode, case_fold, codes[i])
          ways << [1, codes[i]] if folded.size == 1 && folded[0] == codes[i]
          states = [] #: Array[usize]
          ways.uniq.each do |n, code|
            after = at[i + n]
            states << read_folded(code, after) if after
          end
          next if states.empty?

          at[i] = choices(states)
        end
        first = at[0]
        return first if first

        new_state(:fail, 0, 0, 0)
      end

      # An invalid character reads as the code 0.
      #
      #: (u32 code, usize nxt) -> usize
      def read_folded(code, nxt)
        code.zero? ? new_state(:set, zero_set, nxt, 0) : new_state(:code, code, nxt, 0)
      end

      #: (usize block, usize ctx) -> usize
      def emit_term(block, ctx)
        term = @ir.blocks[block].term
        return new_state(:match, 0, 0, 0) if absence_end?(term)

        case term
        when IR::Goto then goto(term.block, ctx)
        when IR::Split then split_state(term.blocks, ctx)
        when IR::Repeat then head_state(block, ctx, 0)
        when IR::RepeatEnd then repeat_end(term.repeat, term.head, term.exit, ctx)
        when IR::Match then new_state(:match, 0, 0, 0)
        when IR::Fail then new_state(:fail, 0, 0, 0)
        else raise Unsupported, 'a terminator that the NFA does not have'
        end
      end

      #: (Array[usize] blocks, usize ctx) -> usize
      def split_state(blocks, ctx)
        choices(blocks.map { goto(it, ctx) })
      end

      #: (usize block, usize ctx) -> usize
      def goto(block, ctx)
        term = @ir.blocks[block].term
        return block_state(block, ctx) unless term.is_a?(IR::Repeat) && @ir.blocks[block].ops.empty?

        head_state(block, within(ctx, block), 0)
      end

      #: (Array[usize] states) -> usize
      def choices(states)
        rest = states.last
        (states.size - 1).times { rest = new_state(:split, 0, states[states.size - 2 - it], rest) }
        rest
      end

      # Without an upper bound, the iterations after the lower bound are one
      # copy.
      #
      #: (usize head, usize ctx, usize k) -> usize
      def head_state(head, ctx, k)
        term = @ir.blocks[head].term
        raise 'the head of a repetition without its terminator' unless term.is_a?(IR::Repeat)

        min, max, _checks_empty = @ir.repeats[term.repeat]
        k = min if max.nil? && k > min
        @head_states[[term.repeat, ctx, k]] ||=
          new_head_state(term.repeat, term.greedy, term.body, block_state(term.exit, ctx), ctx, k)
      end

      # The head after the iterations of the context `inner`, kept with the
      # context unless the count stays at the lower bound.
      #
      #: (usize head, usize inner) -> usize
      def next_head_state(head, inner)
        outer, _, k, = @contexts[inner]
        term = @ir.blocks[head].term
        raise 'the head of a repetition without its terminator' unless term.is_a?(IR::Repeat)

        min, max, _checks_empty = @ir.repeats[term.repeat]
        return head_state(head, outer, k + 1) if max.nil? && k + 1 >= min

        cached = @contexts[inner][6]
        return cached if cached

        at = new_head_state(term.repeat, term.greedy, term.body, @contexts[inner][4], outer, k + 1)
        @contexts[inner][6] = at
        at
      end

      #: (usize repeat, bool greedy, usize body, usize exit_state, usize ctx, usize k) -> usize
      def new_head_state(repeat, greedy, body, exit_state, ctx, k)
        min, max, checks_empty = @ir.repeats[repeat]
        raise Unsupported, 'a repetition that sets a group' if checks_empty && @ir.repeat_sets_groups[repeat]

        # Counted as the GOTO to the head, which `compact` would remove.
        raise TooLarge if @states.size + @skipped_states >= @max_states

        @skipped_states += 1
        return exit_state if max && k >= max

        # Made once for each head, so that the same iterations are the same
        # context.
        @contexts << [ctx, repeat, k, checks_empty ? depth(ctx) + 1 : depth(ctx), exit_state, body, nil, nil]
        @reading_contexts << false
        inner = @contexts.size - 1
        entry = block_state(body, inner)
        if k >= min
          entry = new_state(:loop_enter, depth(ctx), entry, 0) if checks_empty
          entry = greedy ? new_state(:split, 0, entry, exit_state) : new_state(:split, 0, exit_state, entry)
          if max.nil?
            @loop_heads << entry
            @loop_contexts << inner
          end
        end
        entry
      end

      #: (usize repeat, usize head, usize exit_block, usize ctx) -> usize
      def repeat_end(repeat, head, exit_block, ctx)
        raise Unsupported, 'the end of an iteration out of it' if ctx.zero? || @contexts[ctx][1] != repeat

        min, _max, checks_empty = @ir.repeats[repeat]
        outer, _, k, = @contexts[ctx]
        nxt = next_head_state(head, ctx)
        return nxt unless checks_empty && k >= min

        new_state(:loop_end, depth(outer), nxt, block_state(exit_block, outer))
      end

      #: (usize ctx) -> usize
      def depth(ctx) = @contexts[ctx][3]

      # Each state is copied for the least depth `fresh` of the iterations that
      # began since the last character, and LOOP_END ends the repetition if
      # its iteration began since then. Without them, the copies would be the
      # states as they are.
      #
      #: (Array[state] states, usize start) -> rooted
      def unfold_loops(states, start)
        return [states, start] unless states.any? { loop_op?(it[0]) }

        @copies = {}
        @plain_copies = Array.new(states.size, nil)
        @pending_copies = []
        @copied = []
        root = copy(start, nil)
        done = 0 #: usize
        while done < @pending_copies.size
          s, fresh, at = @pending_copies[done]
          done += 1
          op, arg, nxt, alt = states[s]
          case op
          when :code, :set then @copied[at] = [op, arg, copy(nxt, nil), 0]
          when :split then @copied[at] = [op, arg, copy(nxt, fresh), copy(alt, fresh)]
          when :loop_enter
            least = fresh && fresh <= arg ? fresh : arg
            @copied[at] = [:goto, 0, copy(nxt, least), 0]
          when :loop_end
            target = fresh.nil? || fresh > arg ? nxt : alt
            @copied[at] = [:goto, 0, copy(target, fresh && fresh < arg ? fresh : nil), 0]
          when :match, :fail then @copied[at] = [op, 0, 0, 0]
          else @copied[at] = [op, arg, copy(nxt, fresh), 0]
          end
        end
        rooted = compact(@copied, root)
        @copies.clear
        @plain_copies.clear
        @pending_copies.clear
        @copied.clear
        rooted
      end

      #: (op op) -> bool
      def loop_op?(op)
        case op
        when :loop_enter, :loop_end then true
        else false
        end
      end

      #: (usize s, u32? fresh) -> u32
      def copy(s, fresh)
        return @copies[[s, fresh]] ||= new_copy(s, fresh) unless fresh.nil?

        plain = @plain_copies[s]
        return plain if plain

        at = new_copy(s, nil)
        @plain_copies[s] = at
        at
      end

      #: (usize s, u32? fresh) -> u32
      def new_copy(s, fresh)
        raise TooLarge if @copied.size >= @max_states

        @copied << [:goto, 0, 0, 0]
        @pending_copies << [s, fresh, @copied.size - 1]
        @copied.size - 1
      end

      # The states reachable from `root`, renumbered, without GOTO.
      #
      #: (Array[state] states, usize root) -> rooted
      def compact(states, root)
        index = Array.new(states.size, nil) #: Array[u32?]
        path = [] #: Array[u32]
        order = [] #: Array[u32]
        keep(states, index, order, path, root)
        done = 0 #: usize
        while done < order.size
          op, _arg, nxt, alt = states[order[done]]
          done += 1
          count = successor_count(op)
          keep(states, index, order, path, nxt) if count >= 1
          keep(states, index, order, path, alt) if count == 2
        end
        # Leave room for the split and set appended by `add_unanchored_start`.
        out = Intrinsics.array_with_capacity(order.size + 2) #: Array[state]
        order.each do |i|
          op, arg, nxt, alt = states[i]
          count = successor_count(op)
          after = count >= 1 ? renumbered(index, nxt) : 0
          other = count == 2 ? renumbered(index, alt) : 0
          out << [op, arg, after, other]
        end
        [out, renumbered(index, root)]
      end

      # Give every GOTO on the path the same new index as its destination.
      # No new index can equal states.size, which marks a GOTO on the current path.
      #
      #: (Array[state] states, Array[u32?] index, Array[u32] order, Array[u32] path, usize i) -> void
      def keep(states, index, order, path, i)
        while index[i].nil? && states[i][0] == :goto
          index[i] = states.size
          path << i
          i = states[i][2]
        end
        at = index[i]
        raise Unsupported, 'a loop of no state' if !at.nil? && at == states.size

        if at.nil?
          at = order.size
          index[i] = at
          order << i
        end
        index[path.pop] = at until path.empty?
      end

      #: (Array[u32?] index, usize i) -> usize
      def renumbered(index, i)
        at = index[i]
        raise 'a state that compact drops' if at.nil?

        at
      end

      #: (op op) -> usize
      def successor_count(op)
        case op
        when :split, :loop_end then 2
        when :match, :fail then 0
        else 1
        end
      end

      # The reverse NFA: at each state, a choice of the ways the matching came
      # to it, and the match at the start; from a choice of the matches.
      #
      #: (Array[state] states, usize start, predecessors incoming) -> rooted
      def reverse(states, start, incoming)
        starts, preds = incoming
        @states = Array.new(states.size, [:goto, 0, 0, 0])
        ways = [] #: Array[usize]
        states.size.times do |y|
          ways.pop until ways.empty?
          k = starts[y]
          while k < starts[y + 1]
            x = preds[k]
            op, arg, _nxt, _alt = states[x]
            ways << (check?(op) ? new_state(op, arg, x, 0) : x)
            k += 1
          end
          ways << new_state(:match, 0, 0, 0) if y == start
          @states[y] = [:goto, 0, ways.empty? ? new_state(:fail, 0, 0, 0) : choices(ways), 0]
        end
        matches = [] #: Array[usize]
        states.each_with_index { |(op, _, _, _), i| matches << i if op == :match }
        root = matches.empty? ? new_state(:fail, 0, 0, 0) : choices(matches)
        rooted = compact(@states, root)
        @states.clear
        rooted
      end

      # Those of the state `y` are `preds[starts[y]]` up to
      # `preds[starts[y + 1]]`, without an array for each state.
      #
      #: (Array[state] states) -> predecessors
      def predecessors(states)
        starts = Array.new(states.size + 1, 0) #: Array[usize]
        states.each do |op, _, nxt, alt|
          count = successor_count(op)
          starts[nxt + 1] += 1 if count >= 1
          starts[alt + 1] += 1 if count == 2 && alt != nxt
        end
        states.size.times { starts[it + 1] += starts[it] }
        preds = Array.new(starts[states.size], 0) #: Array[usize]
        filled = starts[0, states.size]
        states.each_with_index do |(op, _, nxt, alt), x|
          count = successor_count(op)
          if count >= 1
            preds[filled[nxt]] = x
            filled[nxt] += 1
          end
          next unless count == 2 && alt != nxt

          preds[filled[alt]] = x
          filled[alt] += 1
        end
        [starts, preds]
      end

      #: (op op) -> bool
      def check?(op)
        case op
        when :code, :set, :begin_line, :end_line, :begin_string, :end_string, :end_string_loose, :end_previous_match,
             :word_boundary, :not_word_boundary, :peek
          true
        else false
        end
      end
    end
  end
end
