# frozen_string_literal: true

module Naraku
  class Compiler
    # The NFA of a pattern for the matchings that do not backtrack (see
    # `ink_nfa_t` of naraku/internal/engine.h), made from the IR, and its
    # reverse NFA.
    #
    # A counted repetition is expanded: the iterations under the lower bound
    # are copies of the contents, and each iteration after them is a choice of
    # it and the exit, up to the upper bound; without one, the iterations
    # after the lower bound are a loop over one copy. An optional iteration of
    # a repetition that checks whether its iterations are empty is entered by
    # LOOP_ENTER and ended by LOOP_END, at the depth of the repetitions that
    # check theirs around it. Then each state is copied for the least depth of
    # the iterations that began since the last character (those of the depths
    # from it up to the state did; `unfold_loops`): LOOP_END after an
    # iteration that began since then (an empty one) goes to the exit, and
    # after another to the head, as REPEAT_END does.
    #
    # The IR of a pattern with a construction that the NFA does not have (see
    # `ink_nfa_t`; also a repetition whose contents may set a group and match
    # the empty string, whose check compares the groups) has none, nor the
    # IR of a pattern whose NFA would be larger than its limit (the states
    # that are made, at most `max_states`: `max_nfa_size` of
    # `nk_pattern_limits_t` by the size of a state).
    #
    # It is translated to C (kikyo/README.md).
    class Automaton # :nodoc: # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   # The kind of a state while the automaton is made: those of the NFA
      #   # (`Internal::nfa_op_t`), GOTO, which only goes on to the state
      #   # `next`, and LOOP_ENTER and LOOP_END (`unfold_loops`).
      #   type op = :code | :set | :split | :begin_line | :end_line | :begin_string | :end_string | :end_string_loose
      #           | :begin_matching | :word_boundary | :not_word_boundary | :peek | :save | :match | :fail | :goto
      #           | :loop_enter | :loop_end
      #
      #   # A state while the automaton is made: its kind, and the argument
      #   # and the states after it, as the kind takes them.
      #   %a{fields: op arg next alt}
      #   type state = [op, usize, usize, usize]
      #
      #   # A way to read a part of a string after the case folding: the
      #   # number of its codes, and the code of a character that folds to
      #   # them.
      #   %a{fields: folded_len code}
      #   type fold_way = [usize, u32]
      #
      #   # The states of an automaton, and the state where it begins.
      #   %a{fields: states root}
      #   type rooted = [Array[state], usize]
      #
      #   # The NFA of a pattern (`to_a`): its states, its start, the start
      #   # of a search (a lazy loop over the characters before the start),
      #   # the states of the reverse NFA and its start, and the alphabet.
      #   %a{fields: states start search_start reverse_states reverse_start alphabet}
      #   type nfa = [Array[Alphabet::nfa_state], u32, u32, Array[Alphabet::nfa_state], u32, Alphabet::classes?]
      #
      #   # The automata of a shortest match of an absence operator: its flags
      #   # (`ABSENCE_*`), and the states where the searches begin, the search
      #   # for the nearest end and the one for where the matches of X that
      #   # end there begin (`absences`).
      #   %a{fields: flags search reverse}
      #   type absence = [u32, u32, u32]
      #
      #   # The automata of the absence operators (`absences`): those of each
      #   # shortest match, the states of all of them that read forward and
      #   # those that read backward, and their alphabet.
      #   %a{fields: absences forward_states backward_states alphabet}
      #   type absences = [Array[absence], Array[Alphabet::nfa_state], Array[Alphabet::nfa_state], Alphabet::classes?]
      #
      #   # The automata of the contents X of an absence operator: the one
      #   # that reads in the direction of X, with the lazy loop of the search
      #   # before it, and the reversed one.
      #   %a{fields: search reversed}
      #   type absence_automata = [rooted, rooted]
      #
      #   # A context: the iterations of the counted repetitions around a
      #   # block, the outermost first, each of a repetition after a number
      #   # of the iterations before it. A context is an index of
      #   # `@contexts`, 0 for no iteration; the others are the context of
      #   # the iterations before the last (`parent`), the repetition and
      #   # the number of the last, and the depth of the repetitions that
      #   # check their iterations in it (`depth`).
      #   %a{fields: parent repeat count depth}
      #   type context = [usize, usize, usize, usize]
      #
      #   # A block in a context.
      #   %a{fields: block ctx}
      #   type block_key = [usize, usize]
      #
      #   # The head of a repetition in a context, after `count` iterations.
      #   %a{fields: repeat ctx count}
      #   type head_key = [usize, usize, usize]
      #
      #   # The state (a GOTO) of the first state of a block in a context, to
      #   # be made (`forward`).
      #   %a{fields: at block ctx}
      #   type pending_block = [usize, usize, usize]
      #
      #   # A state reached with the least depth of the iterations that began
      #   # since the last character (nil for none), which has a copy of its
      #   # own (`unfold_loops`).
      #   %a{fields: state fresh}
      #   type copy_key = [usize, usize?]
      #
      #   # A copy of a state to be made: the state, the depth, and the copy.
      #   %a{fields: state fresh at}
      #   type pending_copy = [usize, usize?, usize]
      #
      #   # The states that go to each state (`predecessors`): where those of
      #   # each state begin, and the states.
      #   %a{fields: starts preds}
      #   type predecessors = [Array[usize], Array[usize]]

      # The flags of the automata of an absence operator (`ink_absence_flag_t`).
      ABSENCE_BACKWARD = 1 #: u32
      ABSENCE_DFA = 2 #: u32
      ABSENCE_REUSABLE = 4 #: u32

      # The newline, which `.` does not match without the multiline option.
      NEWLINE = 0x0A #: u32

      # The most states of an automaton, whatever its limit: their indices,
      # and those of the two states of the search after them, are of `u32`
      # (`ink_nfa_state_t`).
      MAX_STATES = 0x7FFF_FFFF #: usize

      # A construction that the NFA does not have.
      class Unsupported < StandardError; end

      # The NFA would be larger than its limit.
      class TooLarge < Unsupported; end

      # @rbs @ir: IR
      # @rbs @enc: C::Encoding
      # @rbs @max_states: usize
      # @rbs @too_large: bool
      # @rbs @absence: usize?
      # @rbs @backward: bool
      # @rbs @states: Array[state]
      # @rbs @block_states: Hash[block_key, usize]
      # @rbs @head_states: Hash[head_key, usize]
      # @rbs @pending_blocks: Array[pending_block]
      # @rbs @contexts: Array[context]
      # @rbs @repeat_regions: Array[usize?]
      # @rbs @copies: Hash[copy_key, usize]
      # @rbs @plain_copies: Array[usize?]
      # @rbs @pending_copies: Array[pending_copy]
      # @rbs @copied: Array[state]
      # @rbs @visits: Array[usize]
      # @rbs @visit: usize

      # The automata of the IR `ir` in `enc`, of at most `max_states` states
      # each.
      #
      #: (IR ir, C::Encoding enc, usize max_states) -> void
      def initialize(ir, enc, max_states)
        @ir = ir
        @enc = enc
        @max_states = [max_states, MAX_STATES].min
        @too_large = false
        # The shortest match whose contents X the automaton is of (its end is
        # the match), and whether X is read backward; `nil` for the pattern.
        @absence = nil
        @backward = false
        # The last walk of the blocks that reached each block (a number of
        # `new_visit`).
        @visits = Array.new(ir.blocks.size, 0)
        @visit = 0
      end

      # The NFA of the pattern, or nil if the pattern has a construction that
      # the NFA does not have, or the NFA would be larger than its limit
      # (`too_large?`). The reverse NFA has no states if the pattern has `\G`
      # or it would be larger than the limit; the alphabet is nil if it would
      # have too many classes.
      #
      #: () -> nfa?
      def to_a
        check_constructions(0)
        states, start = forward(0)
        states, start = unfold_loops(states, start)
        reverse_states, reverse_start = reverse_of(states, start)
        search_start = states.size
        states << [:split, 0, start, search_start + 1]
        states << [:set, @ir.set([[0, CodeRanges::MAX_CODE]]), search_start, 0]
        nfa = nfa_states(states)
        alphabet = Alphabet.of(@ir, nfa)
        [nfa, start, search_start, nfa_states(reverse_states), reverse_start, alphabet]
      rescue TooLarge
        @too_large = true
        nil
      rescue Unsupported
        nil
      end

      # Whether `to_a` made no NFA because it would be larger than its limit:
      # the pattern has none of the operations and the terminators that the
      # NFA does not have.
      #
      #: () -> bool
      def too_large? = @too_large

      # The automata of the contents X of the absence operators, by which the
      # DFAs find the nearest end of a shortest match (see `ink_absence_t`):
      # for each shortest match, its flags and the states where the searches
      # begin, the search for the nearest end (in the direction of X, from a
      # position, a lazy loop over the characters before X), and the one for
      # where the matches of X that end there begin (in the other direction,
      # from the end), and the states of all of them that read forward and
      # those that read backward, and their alphabet. A shortest match has no
      # automata if X has a construction that the NFA does not have or `\G`,
      # or if they would be larger than the limit of the NFA with those before
      # it; the alphabet is nil if none has (or it would have too many
      # classes, and then none has).
      #
      #: () -> absences
      def absences
        forward_states = [] #: Array[state]
        backward_states = [] #: Array[state]
        absences = [] #: Array[absence]
        successors = [] #: Array[Array[usize]]
        @ir.blocks.each { successors << @ir.successors(it.term) } # rubocop:disable Style/MapIntoArray
        @ir.shortest_match_contents.each_with_index do |(entry, backward), index|
          flags = (backward ? ABSENCE_BACKWARD : 0) | (reusable?(entry, index, successors) ? ABSENCE_REUSABLE : 0) #: u32
          automata = absence_automata(entry, index, backward, @max_states - forward_states.size - backward_states.size)
          unless automata
            absences << [flags, 0, 0]
            next
          end

          # The search reads in the direction of X, and the reversed one in
          # the other.
          search, reversed = automata
          search_start = append(backward ? backward_states : forward_states, search)
          reverse_start = append(backward ? forward_states : backward_states, reversed)
          absences << [flags | ABSENCE_DFA, search_start, reverse_start]
        end
        alphabet = nil #: Alphabet::classes?
        alphabet = Alphabet.of(@ir, nfa_states(forward_states + backward_states)) unless forward_states.empty?
        unless alphabet
          # None has its automata: the flags without `ABSENCE_DFA`.
          absences.each_with_index do |(flags, _, _), i|
            absences[i] = [flags & (ABSENCE_BACKWARD | ABSENCE_REUSABLE), 0, 0]
          end
          forward_states = []
          backward_states = []
        end
        [absences, nfa_states(forward_states), nfa_states(backward_states), alphabet]
      end

      private

      # Whether the nearest end of the shortest match `index` of an absence
      # operator, whose contents X begin at `entry`, depends only on the
      # position: X reads no groups (by a back reference or a condition),
      # neither where the matching began (`\G`), and makes no call.
      # `successors` are those of the blocks.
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

      # Whether an operation reads the groups (a back reference) or where the
      # matching began (`\G`).
      #
      #: (IR::op op) -> bool
      def reads_groups_or_start?(op)
        case op
        when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack, IR::BackRefLevel, IR::BackRefLevelBack,
             IR::BackRefLevelFold, IR::BackRefLevelFoldBack
          true
        when IR::Assert then op.assertion == :begin_matching
        else false
        end
      end

      # The automata of X of the shortest match `index` that begins at
      # `entry` (read backward if `backward`), of at most `room` states, or
      # nil (`contents_automata`).
      #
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

      # The automata of X from `entry`, for `absence_automata`, or nil if X
      # has a construction that the NFA does not have or `\G`, or if they
      # would have more than `room` states.
      #
      #: (usize entry, usize room) -> absence_automata?
      def contents_automata(entry, room)
        check_constructions(entry)
        states, start = forward(entry)
        states, start = unfold_loops(states, start)
        raise Unsupported, 'where the matching began' if states.any? { it[0] == :begin_matching }

        reversed = reverse(states, start)
        any = @ir.set([[0, CodeRanges::MAX_CODE]])
        search = states.size
        states << [:split, 0, start, search + 1]
        states << [:set, any, search, 0]
        raise TooLarge if states.size + reversed[0].size > room

        [[states, search], reversed]
      rescue Unsupported
        nil
      end

      # Appends the states of an automaton to `all`, renumbered after those
      # there: returns where its root is.
      #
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

      # Raises `Unsupported` if a block that the pattern reaches from `entry`
      # has an operation or a terminator that the NFA does not have, or is the
      # head of a repetition that checks whether its iterations are empty and
      # sets a group: before the states are made, so that such a pattern is
      # not taken as too large.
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
            # The check of a repetition that sets a group compares the groups.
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

      # Whether the NFA has an operation: those of the contents of an absence
      # operator read backward (in a lookbehind), whose automaton reads the
      # string backward, are read backward.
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

      # The reverse NFA, or none (no states) if the pattern has `\G` or it
      # would have too many states.
      #
      #: (Array[state] states, usize start) -> rooted
      def reverse_of(states, start)
        return [[], 0] if states.any? { it[0] == :begin_matching }

        reverse(states, start)
      rescue Unsupported
        [[], 0]
      end

      # The states of the NFA (`ink_nfa_state_t`), which have no GOTO,
      # LOOP_ENTER and LOOP_END: the argument of SPLIT is its other state.
      #
      #: (Array[state] states) -> Array[Alphabet::nfa_state]
      def nfa_states(states)
        out = Array.new(states.size, [Internal::NFA_FAIL, 0, 0]) #: Array[Alphabet::nfa_state]
        states.each_with_index { |(op, arg, nxt, alt), i| out[i] = [nfa_op(op), op == :split ? alt : arg, nxt] }
        out
      end

      #: (op op) -> Internal::nfa_op_t
      def nfa_op(op)
        case op
        when :code then Internal::NFA_CODE
        when :set then Internal::NFA_SET
        when :split then Internal::NFA_SPLIT
        when :begin_line then Internal::NFA_BEGIN_LINE
        when :end_line then Internal::NFA_END_LINE
        when :begin_string then Internal::NFA_BEGIN_STRING
        when :end_string then Internal::NFA_END_STRING
        when :end_string_loose then Internal::NFA_END_STRING_LOOSE
        when :begin_matching then Internal::NFA_BEGIN_MATCHING
        when :word_boundary then Internal::NFA_WORD_BOUNDARY
        when :not_word_boundary then Internal::NFA_NOT_WORD_BOUNDARY
        when :peek then Internal::NFA_PEEK
        when :save then Internal::NFA_SAVE
        when :match then Internal::NFA_MATCH
        when :fail then Internal::NFA_FAIL
        else raise 'a state that the NFA does not have'
        end
      end

      # Whether a terminator is the end of the contents of the absence
      # operator that the automaton is of, its match.
      #
      #: (IR::term? term) -> bool
      def absence_end?(term)
        absence = @absence
        !absence.nil? && term.is_a?(IR::ShortestMatchEnd) && term.shortest_match == absence
      end

      # The states of the NFA from the block `entry` (with GOTO, LOOP_ENTER
      # and LOOP_END), and the start. The contents of an absence operator read
      # backward are read as their operations read the string: their
      # characters from the last.
      #
      #: (usize entry) -> rooted
      def forward(entry)
        @states = []
        @block_states = {}
        @head_states = {}
        @pending_blocks = []
        @contexts = [[0, 0, 0, 0]]
        @repeat_regions = Array.new(@ir.repeats.size, nil)
        @ir.regions.each_with_index do |region, i|
          kind = region.kind
          @repeat_regions[kind.repeat] = i if kind.is_a?(IR::RepeatRegion)
        end
        start = block_state(entry, 0)
        done = 0 #: usize
        while done < @pending_blocks.size
          at, block, ctx = @pending_blocks[done]
          done += 1
          @states[at][2] = emit_block(block, ctx)
        end
        rooted = compact(@states, start)
        # The tables of the walk are not read after it.
        @states.clear
        @block_states.clear
        @head_states.clear
        @pending_blocks.clear
        @contexts.clear
        @repeat_regions.clear
        rooted
      end

      #: (op op, usize arg, usize nxt, usize alt) -> usize
      def new_state(op, arg, nxt, alt)
        raise TooLarge if @states.size >= @max_states

        @states << [op, arg, nxt, alt]
        @states.size - 1
      end

      # The state where the block begins in the context `ctx`: the iterations
      # of the counted repetitions around it (the outermost first).
      #
      #: (usize block, usize ctx) -> usize
      def block_state(block, ctx)
        inner = within(ctx, block)
        @block_states[[block, inner]] ||= new_block_state(block, inner)
      end

      # A GOTO to the first state of the block in the context, which is made
      # after the states of the blocks before it.
      #
      #: (usize block, usize ctx) -> usize
      def new_block_state(block, ctx)
        at = new_state(:goto, 0, 0, 0)
        @pending_blocks << [at, block, ctx]
        at
      end

      # The context restricted to the repetitions whose regions have the
      # block: the region of each iteration of a context is in those of the
      # iterations before it, so those whose regions have the block are the
      # first ones, up to the last that has it.
      #
      #: (usize ctx, usize block) -> usize
      def within(ctx, block)
        region = @ir.blocks[block].region
        ctx = @contexts[ctx][0] while ctx != 0 && !inside?(region, repeat_region(@contexts[ctx][1]))
        ctx
      end

      # The region of the contents of a counted repetition.
      #
      #: (usize repeat) -> usize
      def repeat_region(repeat)
        region = @repeat_regions[repeat]
        raise 'a counted repetition without its region' if region.nil?

        region
      end

      # Whether the region `region` is `outer` or in it: a region is made
      # after those around it.
      #
      #: (usize? region, usize outer) -> bool
      def inside?(region, outer)
        while region
          return region == outer if region <= outer

          region = @ir.regions[region].parent
        end
        false
      end

      # Emits the operations and the terminator of a block: returns its first
      # state.
      #
      #: (usize block, usize ctx) -> usize
      def emit_block(block, ctx)
        ops = @ir.blocks[block].ops
        nxt = emit_term(block, ctx)
        ops.size.times { nxt = emit_op(ops[ops.size - 1 - it], nxt) }
        nxt
      end

      #: (IR::op op, usize nxt) -> usize
      def emit_op(op, nxt)
        case op
        when IR::Str
          codes = decode(@ir.strs[op.str])
          codes.size.times { nxt = new_state(:code, codes[codes.size - 1 - it], nxt, 0) }
          nxt
        when IR::StrBack
          codes = decode(@ir.strs[op.str])
          codes.each { nxt = new_state(:code, it, nxt, 0) }
          nxt
        when IR::CharSet, IR::CharSetBack then new_state(:set, op.set, nxt, 0)
        when IR::Any, IR::AnyBack then new_state(:set, @ir.set([[0, CodeRanges::MAX_CODE]]), nxt, 0)
        when IR::AnyButNewline, IR::AnyButNewlineBack
          new_state(:set, @ir.set([[0, NEWLINE - 1], [NEWLINE + 1, CodeRanges::MAX_CODE]]), nxt, 0)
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

      # The kind of the state of an assertion of the same name. (A table of
      # a Hash would need its entries, which a Hash of the subset does not
      # have.)
      #
      #: (IR::assertion assertion) -> op
      def assertion_op(assertion)
        case assertion # rubocop:disable Style/HashLikeCase
        when :begin_line then :begin_line
        when :end_line then :end_line
        when :begin_string then :begin_string
        when :end_string then :end_string
        when :end_string_loose then :end_string_loose
        when :begin_matching then :begin_matching
        end
      end

      # The codes of the characters of a string, which are all valid.
      #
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

      # The characters whose case foldings, joined, are the codes of a string
      # (as STR_FOLD reads them): from each code, a choice of the characters
      # whose foldings are the codes from it (and of the code, if it is its
      # own), each to the code after those. The code 0 is also an invalid
      # character.
      #
      #: (usize fold_str, usize fold, usize nxt) -> usize
      def emit_fold(fold_str, fold, nxt)
        codes = @ir.fold_strs[fold_str]
        charset_mode, case_fold = @ir.case_fold_of(fold)
        at = Array.new(codes.size + 1, nil) #: Array[usize?]
        at[codes.size] = nxt
        codes.size.times do |k|
          i = codes.size - 1 - k
          ways = [] #: Array[fold_way]
          unfolded = C.encoding_unfold(@enc, charset_mode, case_fold, codes[i, C::MAX_FOLD_LEN])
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

      # A character of the code `code` as STR_FOLD reads it: an invalid one
      # reads as the code 0.
      #
      #: (u32 code, usize nxt) -> usize
      def read_folded(code, nxt)
        code.zero? ? new_state(:set, @ir.set([[0, 0]]), nxt, 0) : new_state(:code, code, nxt, 0)
      end

      # The state of the terminator of a block.
      #
      #: (usize block, usize ctx) -> usize
      def emit_term(block, ctx)
        term = @ir.blocks[block].term
        return new_state(:match, 0, 0, 0) if absence_end?(term)

        case term
        when IR::Goto then goto(term.block, ctx)
        when IR::Split
          states = [] #: Array[usize]
          term.blocks.each { states << goto(it, ctx) } # rubocop:disable Style/MapIntoArray
          choices(states)
        when IR::Repeat then head_state(block, ctx, 0)
        when IR::RepeatEnd then repeat_end(term.repeat, term.head, term.exit, ctx)
        when IR::Match then new_state(:match, 0, 0, 0)
        when IR::Fail then new_state(:fail, 0, 0, 0)
        else raise Unsupported, 'a terminator that the NFA does not have'
        end
      end

      # The state of the block that a terminator goes to: the head of a
      # repetition is entered with no iteration yet.
      #
      #: (usize block, usize ctx) -> usize
      def goto(block, ctx)
        term = @ir.blocks[block].term
        return block_state(block, ctx) unless term.is_a?(IR::Repeat) && @ir.blocks[block].ops.empty?

        head_state(block, within(ctx, block), 0)
      end

      # A choice of the states, in their order.
      #
      #: (Array[usize] states) -> usize
      def choices(states)
        rest = states.last
        (states.size - 1).times { rest = new_state(:split, 0, states[states.size - 2 - it], rest) }
        rest
      end

      # The head of the repetition of the block `head` after `k` iterations:
      # to the exit at the upper bound, to the contents under the lower bound,
      # otherwise a choice of an iteration (entered by LOOP_ENTER if it checks
      # it) and the exit. Without an upper bound, those after the lower bound
      # are one copy.
      #
      #: (usize head, usize ctx, usize k) -> usize
      def head_state(head, ctx, k)
        term = @ir.blocks[head].term
        raise 'the head of a repetition without its terminator' unless term.is_a?(IR::Repeat)

        min, max, _checks_empty = @ir.repeats[term.repeat]
        k = min if max.nil? && k > min
        @head_states[[term.repeat, ctx, k]] ||= new_head_state(term.repeat, term.greedy, term.body, term.exit, ctx, k)
      end

      #: (usize repeat, bool greedy, usize body, usize exit_block, usize ctx, usize k) -> usize
      def new_head_state(repeat, greedy, body, exit_block, ctx, k)
        min, max, checks_empty = @ir.repeats[repeat]
        raise Unsupported, 'a repetition that sets a group' if checks_empty && @ir.repeat_sets_groups[repeat]

        at = new_state(:goto, 0, 0, 0)
        exit_state = block_state(exit_block, ctx)
        if max && k >= max
          @states[at][2] = exit_state
          return at
        end

        # The context of an iteration after `k`: made once for each head,
        # which `head_state` keeps, so that the same iterations are the same
        # context.
        @contexts << [ctx, repeat, k, checks_empty ? depth(ctx) + 1 : depth(ctx)]
        entry = block_state(body, @contexts.size - 1)
        if k >= min
          entry = new_state(:loop_enter, depth(ctx), entry, 0) if checks_empty
          entry = greedy ? choices([entry, exit_state]) : choices([exit_state, entry])
        end
        @states[at][2] = entry
        at
      end

      # The end of an iteration: to the head after one more (by LOOP_END for
      # an optional iteration of a repetition that checks them).
      #
      #: (usize repeat, usize head, usize exit_block, usize ctx) -> usize
      def repeat_end(repeat, head, exit_block, ctx)
        raise Unsupported, 'the end of an iteration out of it' if ctx.zero? || @contexts[ctx][1] != repeat

        min, _max, checks_empty = @ir.repeats[repeat]
        outer, _, k, = @contexts[ctx]
        nxt = head_state(head, outer, k + 1)
        return nxt unless checks_empty && k >= min

        new_state(:loop_end, depth(outer), nxt, block_state(exit_block, outer))
      end

      # The depth of the repetitions that check their iterations in `ctx`.
      #
      #: (usize ctx) -> usize
      def depth(ctx) = @contexts[ctx][3]

      # The NFA without LOOP_ENTER and LOOP_END: each state reached with the
      # least depth `fresh` of the iterations that began since the last
      # character (nil for none) is a copy (`copy`). LOOP_ENTER sets it, and
      # LOOP_END ends the repetition if its iteration began since then.
      #
      #: (Array[state] states, usize start) -> rooted
      def unfold_loops(states, start)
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
          when :split then @copied[at] = [op, 0, copy(nxt, fresh), copy(alt, fresh)]
          when :loop_enter
            least = fresh && fresh <= arg ? fresh : arg
            @copied[at] = [:goto, 0, copy(nxt, least), 0]
          when :loop_end
            # The iteration began since then if `fresh` is its depth or less:
            # to the exit, with the depth of the repetitions outside it that
            # began since then (nil if none did).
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

      # The copy of the state `s` reached with the least depth `fresh` of
      # `unfold_loops`, which is made after the copies before it. Those
      # reached with none are kept by the states (`@plain_copies`), the
      # others by the states and the depths (`@copies`).
      #
      #: (usize s, usize? fresh) -> usize
      def copy(s, fresh)
        return @copies[[s, fresh]] ||= new_copy(s, fresh) unless fresh.nil?

        plain = @plain_copies[s]
        return plain if plain

        at = new_copy(s, nil)
        @plain_copies[s] = at
        at
      end

      #: (usize s, usize? fresh) -> usize
      def new_copy(s, fresh)
        raise TooLarge if @copied.size >= @max_states

        @copied << [:goto, 0, 0, 0]
        @pending_copies << [s, fresh, @copied.size - 1]
        @copied.size - 1
      end

      # The states reachable from `root`, renumbered from it, with the states
      # that only go on (GOTO) skipped.
      #
      #: (Array[state] states, usize root) -> rooted
      def compact(states, root)
        # The new index of each state kept, given where it is first found, and
        # the states kept in their order.
        index = Array.new(states.size, nil) #: Array[usize?]
        # The states past the GOTOs that `target` found (or more than the
        # states), and its room.
        targets = Array.new(states.size, states.size + 1) #: Array[usize]
        path = [] #: Array[usize]
        order = [] #: Array[usize]
        keep(index, order, target(states, targets, path, root))
        done = 0 #: usize
        while done < order.size
          i = order[done]
          done += 1
          op, _arg, nxt, alt = states[i]
          count = successor_count(op)
          keep(index, order, target(states, targets, path, nxt)) if count >= 1
          keep(index, order, target(states, targets, path, alt)) if count == 2
        end
        out = Array.new(order.size, [:fail, 0, 0, 0]) #: Array[state]
        order.each_with_index do |i, k|
          op, arg, nxt, alt = states[i]
          count = successor_count(op)
          after = count >= 1 ? renumbered(index, target(states, targets, path, nxt)) : 0
          other = count == 2 ? renumbered(index, target(states, targets, path, alt)) : 0
          out[k] = [op, arg, after, other]
        end
        [out, renumbered(index, target(states, targets, path, root))]
      end

      # Keeps the state `i` (`compact`), after those found before it, unless
      # it is kept.
      #
      #: (Array[usize?] index, Array[usize] order, usize i) -> void
      def keep(index, order, i)
        return if index[i]

        index[i] = order.size
        order << i
      end

      # The state where the matching goes on from the state `i`, past the
      # GOTOs. The states found are kept in `targets` for the GOTOs on the
      # way (in `path` meanwhile), so that each GOTO is passed once; a way
      # back to a GOTO on it (marked by `states.size` meanwhile) is a loop.
      #
      #: (Array[state] states, Array[usize] targets, Array[usize] path, usize i) -> usize
      def target(states, targets, path, i)
        while states[i][0] == :goto && targets[i] > states.size
          targets[i] = states.size
          path << i
          i = states[i][2]
        end
        i = targets[i] if states[i][0] == :goto
        raise Unsupported, 'a loop of no state' if i == states.size

        targets[path.pop] = i until path.empty?
        i
      end

      # The new index of a state that `compact` keeps.
      #
      #: (Array[usize?] index, usize i) -> usize
      def renumbered(index, i)
        at = index[i]
        raise 'a state that compact drops' if at.nil?

        at
      end

      # The number of the states after a state of the kind (`next`, and then
      # `alt`).
      #
      #: (op op) -> usize
      def successor_count(op)
        case op
        when :split, :loop_end then 2
        when :match, :fail then 0
        else 1
        end
      end

      # The reverse NFA: at each state, a choice of the ways the matching came
      # to it (from the state before it, read backward if it reads a
      # character), and the match at the start; from a choice of the matches.
      #
      #: (Array[state] states, usize start) -> rooted
      def reverse(states, start)
        starts, preds = predecessors(states)
        @states = []
        states.size.times { @states << [:goto, 0, 0, 0] }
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
          @states[y][2] = ways.empty? ? new_state(:fail, 0, 0, 0) : choices(ways)
        end
        matches = [] #: Array[usize]
        states.each_with_index { |(op, _, _, _), i| matches << i if op == :match }
        root = matches.empty? ? new_state(:fail, 0, 0, 0) : choices(matches)
        rooted = compact(@states, root)
        @states.clear
        rooted
      end

      # The states that go to each state, each once and in their order: those
      # of the state `y` are `preds[starts[y]]` up to `preds[starts[y + 1]]`
      # (without an array for each state).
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

      # Whether a state reads a character or checks the position, as its
      # reversed one does.
      #
      #: (op op) -> bool
      def check?(op)
        case op
        when :code, :set, :begin_line, :end_line, :begin_string, :end_string, :end_string_loose, :begin_matching,
             :word_boundary, :not_word_boundary, :peek
          true
        else false
        end
      end
    end
  end
end
