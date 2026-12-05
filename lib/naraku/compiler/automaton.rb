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
    # IR of a pattern whose NFA would be larger than its limit
    # (`max_nfa_size` of `nk_pattern_limits_t`: the states that are made,
    # `Program::NFA_STATE_SIZE` bytes each).
    class Automaton # :nodoc:
      OPS = Program::NFA_OPS.each_with_index.to_h.freeze

      # The states that read a character or check the position, and their
      # reversed ones too.
      CHECKS = %i[code set begin_line end_line begin_string end_string end_string_loose begin_matching word_boundary
                  not_word_boundary peek].freeze

      # The operations of the IR that the NFA has.
      IR_OPS = [
        IR::Str, IR::CharSet, IR::Any, IR::AnyButNewline, IR::StrFold, IR::Assert, IR::Peek, IR::WordBoundary,
        IR::NotWordBoundary, IR::CaptureBegin, IR::CaptureEnd, IR::Keep, IR::RepeatInit
      ].freeze

      # Those of the contents of an absence operator read backward (in a
      # lookbehind), whose automaton reads the string backward.
      BACKWARD_OPS = [
        IR::StrBack, IR::CharSetBack, IR::AnyBack, IR::AnyButNewlineBack, IR::Assert, IR::Peek, IR::WordBoundary,
        IR::NotWordBoundary, IR::CaptureBegin, IR::CaptureEndBack, IR::Keep, IR::RepeatInit
      ].freeze

      # The flags of the automata of an absence operator (`ink_absence_flag_t`).
      ABSENCE_BACKWARD = 1
      ABSENCE_DFA = 2
      ABSENCE_REUSABLE = 4

      # A construction that the NFA does not have.
      class Unsupported < StandardError; end

      # The NFA would be larger than its limit.
      class TooLarge < Unsupported; end

      def initialize(ir, enc, max_nfa_size: Parser::DEFAULT_MAX_NFA_SIZE)
        @ir = ir
        @enc = enc
        @max_states = max_nfa_size / Program::NFA_STATE_SIZE
        @too_large = false
        # The shortest match whose contents X the automaton is of (its end is
        # the match), and whether X is read backward; `nil` for the pattern.
        @absence = nil
        @backward = false
      end

      # `[states, start, search_start, reverse_states, reverse_start,
      # alphabet]` (the argument of `Naraku::Program.new`), or nil if the
      # pattern has a construction that the NFA does not have, or the NFA
      # would be larger than its limit (`too_large?`). The reverse NFA has no
      # states if the pattern has `\G` or it would be larger than the limit;
      # the alphabet is nil if it would have too many classes.
      def to_a
        check_constructions(0)
        states, start = unfold_loops(*forward(0))
        reverse_states, reverse_start = reverse_of(states, start)
        search_start = states.size
        any = @ir.set([[0, MAX_CODE]])
        states += [[:split, 0, start, search_start + 1], [:set, any, search_start, 0]]
        alphabet = Alphabet.of(@ir, states)
        [encode(states), start, search_start, encode(reverse_states || []), reverse_start || 0, alphabet]
      rescue TooLarge
        @too_large = true
        nil
      rescue Unsupported
        nil
      end

      # Whether `to_a` made no NFA because it would be larger than its limit:
      # the pattern has none of the operations and the terminators that the
      # NFA does not have.
      def too_large? = @too_large

      # The automata of the contents X of the absence operators, by which the
      # DFAs find the nearest end of a shortest match (see `ink_absence_t`):
      # `[absences, states, reverse_states, alphabet]`, the states of all of
      # them that read forward and those that read backward, their alphabet,
      # and for each shortest match, its flags (`ABSENCE_*`) and the states
      # where the searches begin: the search for the nearest end (in the
      # direction of X, from a position, a lazy loop over the characters
      # before X), and the one for where the matches of X that end there begin
      # (in the other direction, from the end), in a row. A shortest match has
      # no automata if X has a construction that the NFA does not have or
      # `\G`, or if they would be larger than the limit of the NFA with those
      # before it; the alphabet is nil if none has (or it would have too many
      # classes, and then none has).
      def absences
        forward_states = []
        backward_states = []
        absences = @ir.shortest_match_contents.each_with_index.flat_map do |(entry, backward), index|
          flags = (backward ? ABSENCE_BACKWARD : 0) | (reusable?(entry, index) ? ABSENCE_REUSABLE : 0)
          automata = absence_automata(entry, index, backward, @max_states - forward_states.size - backward_states.size)
          next [flags, 0, 0] unless automata

          along, against = backward ? [backward_states, forward_states] : [forward_states, backward_states]
          [flags | ABSENCE_DFA, append(along, *automata[0]), append(against, *automata[1])]
        end
        alphabet = forward_states.empty? ? nil : Alphabet.of(@ir, forward_states + backward_states)
        unless alphabet
          absences = absences.each_slice(3).flat_map { |flags, _, _| [flags & ~ABSENCE_DFA, 0, 0] }
          forward_states = backward_states = []
        end
        [absences, encode(forward_states), encode(backward_states), alphabet]
      end

      private

      # Whether the nearest end of the shortest match `index` of an absence
      # operator, whose contents X begin at `entry`, depends only on the
      # position: X reads no groups (by a back reference or a condition),
      # neither where the matching began (`\G`), and makes no call.
      def reusable?(entry, index)
        seen = { entry => true }
        pending = [entry]
        until pending.empty?
          block = @ir.blocks[pending.pop]
          reads = block.ops.any? do |op|
            IR::BACK_REFS.include?(op.class) || (op.is_a?(IR::Assert) && op.assertion == :begin_matching)
          end
          term = block.term
          return false if reads || [IR::IfSet, IR::IfSetLevel, IR::Call].include?(term.class)
          next if term.is_a?(IR::ShortestMatchEnd) && term.shortest_match == index

          @ir.successors(term).each do |s|
            pending << s unless seen[s]
            seen[s] = true
          end
        end
        true
      end

      # The automata of X of the shortest match `index` that begins at
      # `entry` (read backward if `backward`), of at most `room` states: the
      # one that reads in the direction of X with the lazy loop of the search
      # before it, and the reversed one, each `[states, root]`; or nil.
      def absence_automata(entry, index, backward, room)
        max_states = @max_states
        @absence = index
        @backward = backward
        @max_states = room
        check_constructions(entry)
        states, start = unfold_loops(*forward(entry))
        raise Unsupported, 'where the matching began' if states.any? { it[0] == :begin_matching }

        reversed, reversed_start = reverse(states, start)
        any = @ir.set([[0, MAX_CODE]])
        search = states.size
        states += [[:split, 0, start, search + 1], [:set, any, search, 0]]
        raise TooLarge if states.size + reversed.size > room

        [[states, search], [reversed, reversed_start]]
      rescue Unsupported
        nil
      ensure
        @absence = nil
        @backward = false
        @max_states = max_states
      end

      # Appends the states `states` to `all`, renumbered after those there:
      # returns where `root` of them is.
      def append(all, states, root)
        offset = all.size
        states.each do |op, arg, nxt, alt|
          succ = successors([op, arg, nxt, alt])
          all << [op, arg, succ.empty? ? 0 : nxt + offset, succ.size == 2 ? alt + offset : 0]
        end
        root + offset
      end

      # Raises `Unsupported` if a block that the pattern reaches from `entry`
      # has an operation or a terminator that the NFA does not have, or is the
      # head of a repetition that checks whether its iterations are empty and
      # sets a group: before the states are made, so that such a pattern is
      # not taken as too large.
      def check_constructions(entry)
        ops = @backward ? BACKWARD_OPS : IR_OPS
        seen = {}
        queue = [entry]
        until queue.empty?
          block = queue.shift
          next if seen[block]

          seen[block] = true
          @ir.blocks[block].ops.each { raise Unsupported, it.kind.to_s unless ops.include?(it.class) }
          term = @ir.blocks[block].term
          next if absence_end?(term)

          case term
          when IR::Goto then queue << term.block
          when IR::Split then queue.concat(term.blocks)
          when IR::Repeat
            checks_empty = @ir.repeats[term.repeat][2]
            raise Unsupported, 'a repetition that sets a group' if checks_empty && @ir.repeat_sets_groups[term.repeat]

            queue.push(term.body, term.exit)
          when IR::RepeatEnd then queue.push(term.head, term.exit)
          when IR::Match, IR::Fail then nil
          else raise Unsupported, term.kind.to_s
          end
        end
      end

      # The reverse NFA, or nil if the pattern has `\G` or it would have too
      # many states.
      def reverse_of(states, start)
        return nil if states.any? { it[0] == :begin_matching }

        reverse(states, start)
      rescue Unsupported
        nil
      end

      def encode(states) = states.flat_map { |op, arg, nxt, alt| [OPS.fetch(op), arg, nxt, alt] }

      # Whether a terminator is the end of the contents of the absence
      # operator that the automaton is of, its match.
      def absence_end?(term) = @absence && term.is_a?(IR::ShortestMatchEnd) && term.shortest_match == @absence

      # The states of the NFA from the block `entry` (each `[op, arg, next,
      # alt]`, with GOTO, LOOP_ENTER and LOOP_END), and the start. The
      # contents of an absence operator read backward are read as their
      # operations read the string: their characters from the last.
      def forward(entry)
        @states = []
        @block_states = {}
        @head_states = {}
        @work = []
        @repeat_regions = {}
        @ir.regions.each_with_index { |region, i| @repeat_regions[region.kind.repeat] = i if region.kind.is_a?(IR::RepeatRegion) }
        start = block_state(entry, [])
        until @work.empty?
          at, block, ctx = @work.shift
          @states[at][2] = emit_block(block, ctx)
        end
        compact(@states, [start])
      end

      def new_state(op, arg = 0, nxt = 0, alt = 0)
        raise TooLarge if @states.size >= @max_states

        @states << [op, arg, nxt, alt]
        @states.size - 1
      end

      # The state where the block begins in the context `ctx`: the iterations
      # of the counted repetitions around it (`[repeat, copy]`, the outermost
      # first).
      def block_state(block, ctx)
        ctx = within(ctx, block)
        @block_states[[block, ctx]] ||= begin
          at = new_state(:goto)
          @work << [at, block, ctx]
          at
        end
      end

      # The context restricted to the repetitions whose regions have the block.
      def within(ctx, block)
        region = @ir.blocks[block].region
        ctx.take_while { |repeat, _| inside?(region, @repeat_regions.fetch(repeat)) }
      end

      def inside?(region, outer)
        region = @ir.regions[region].parent while region && region != outer
        region == outer
      end

      # Emits the operations and the terminator of a block: returns its first
      # state.
      def emit_block(block, ctx)
        nxt = emit_term(@ir.blocks[block].term, ctx)
        @ir.blocks[block].ops.reverse_each { nxt = emit_op(it, nxt) }
        nxt
      end

      def emit_op(op, nxt)
        case op
        when IR::Str
          decode(@ir.strs[op.str]).reverse_each.inject(nxt) { |rest, code| new_state(:code, code, rest) }
        when IR::StrBack then decode(@ir.strs[op.str]).inject(nxt) { |rest, code| new_state(:code, code, rest) }
        when IR::CharSet, IR::CharSetBack then new_state(:set, op.set, nxt)
        when IR::Any, IR::AnyBack then new_state(:set, @ir.set([[0, MAX_CODE]]), nxt)
        when IR::AnyButNewline, IR::AnyButNewlineBack
          new_state(:set, @ir.set([[0, NEWLINE - 1], [NEWLINE + 1, MAX_CODE]]), nxt)
        when IR::StrFold then emit_fold(op.fold_str, op.fold, nxt)
        when IR::Assert then new_state(op.assertion, 0, nxt)
        when IR::Peek then new_state(:peek, op.table, nxt)
        when IR::WordBoundary then new_state(:word_boundary, op.set, nxt)
        when IR::NotWordBoundary then new_state(:not_word_boundary, op.set, nxt)
        when IR::CaptureBegin then new_state(:save, 2 * op.group, nxt)
        when IR::CaptureEnd, IR::CaptureEndBack then new_state(:save, (2 * op.group) + 1, nxt)
        when IR::Keep then new_state(:save, 0, nxt)
        when IR::RepeatInit then nxt
        else raise Unsupported, op.kind.to_s
        end
      end

      # The codes of the characters of a string, which are all valid.
      def decode(bytes)
        codes = []
        until bytes.empty?
          status, len, code = @enc.next_char(bytes)
          raise Unsupported, 'an invalid string' unless status == :valid

          codes << code
          bytes = bytes.byteslice(len, bytes.bytesize - len)
        end
        codes
      end

      # The characters whose case foldings, joined, are the codes of a string
      # (as STR_FOLD reads them): from each code, a choice of the characters
      # whose foldings are the codes from it (and of the code, if it is its
      # own), each to the code after those. The code 0 is also an invalid
      # character.
      def emit_fold(fold_str, fold, nxt)
        codes = @ir.fold_strs[fold_str]
        mode, *case_fold = @ir.folds[fold]
        case_fold = CaseFold.from_ext(*case_fold)
        mode = Encoding::MODES.key(mode)
        at = Array.new(codes.size + 1)
        at[codes.size] = nxt
        (codes.size - 1).downto(0) do |i|
          ways = @enc.unfold(codes[i, Encoding::MAX_FOLD_LEN], case_fold, mode:)
          ways << [1, codes[i]] if @enc.fold(codes[i], case_fold, mode:) == [codes[i]]
          ways = ways.uniq.select { |n, _| at[i + n] }
          next if ways.empty?

          at[i] = choices(ways.map { |n, code| read_folded(code, at[i + n]) })
        end
        at[0] || new_state(:fail)
      end

      # A character of the code `code` as STR_FOLD reads it: an invalid one
      # reads as the code 0.
      def read_folded(code, nxt)
        code.zero? ? new_state(:set, @ir.set([[0, 0]]), nxt) : new_state(:code, code, nxt)
      end

      def emit_term(term, ctx)
        return new_state(:match) if absence_end?(term)

        case term
        when IR::Goto then goto(term.block, ctx)
        when IR::Split then choices(term.blocks.map { goto(it, ctx) })
        when IR::Repeat then head_state(term, ctx, 0)
        when IR::RepeatEnd then repeat_end(term, ctx)
        when IR::Match then new_state(:match)
        when IR::Fail then new_state(:fail)
        else raise Unsupported, term.kind.to_s
        end
      end

      # The state of the block that a terminator goes to: the head of a
      # repetition is entered with no iteration yet.
      def goto(block, ctx)
        term = @ir.blocks[block].term
        return block_state(block, ctx) unless term.is_a?(IR::Repeat) && @ir.blocks[block].ops.empty?

        head_state(term, within(ctx, block), 0)
      end

      def choices(states)
        states.reverse.inject { |rest, first| new_state(:split, 0, first, rest) }
      end

      # The head of a repetition after `k` iterations: to the exit at the
      # upper bound, to the contents under the lower bound, otherwise a choice
      # of an iteration (entered by LOOP_ENTER if it checks it) and the exit.
      # Without an upper bound, those after the lower bound are one copy.
      def head_state(term, ctx, k)
        repeat = term.repeat
        min, max, checks_empty = @ir.repeats[repeat]
        k = min if max.nil? && k > min
        @head_states[[repeat, ctx, k]] ||= begin
          raise Unsupported, 'a repetition that sets a group' if checks_empty && @ir.repeat_sets_groups[repeat]

          at = new_state(:goto)
          exit_state = block_state(term.exit, ctx)
          @states[at][2] =
            if max && k >= max
              exit_state
            else
              entry = block_state(term.body, ctx + [[repeat, k]])
              if k < min
                entry
              else
                entry = new_state(:loop_enter, depth(ctx), entry) if checks_empty
                choices(term.greedy ? [entry, exit_state] : [exit_state, entry])
              end
            end
          at
        end
      end

      # The end of an iteration: to the head after one more (by LOOP_END for
      # an optional iteration of a repetition that checks them).
      def repeat_end(term, ctx)
        repeat = term.repeat
        raise Unsupported, 'the end of an iteration out of it' unless ctx.last&.first == repeat

        min, _, checks_empty = @ir.repeats[repeat]
        k = ctx.last[1]
        outer = ctx[0...-1]
        nxt = head_state(@ir.blocks[term.head].term, outer, k + 1)
        return nxt unless checks_empty && k >= min

        new_state(:loop_end, depth(outer), nxt, block_state(term.exit, outer))
      end

      # The depth of the repetitions that check their iterations in `ctx`.
      def depth(ctx) = ctx.count { |repeat, _| @ir.repeats[repeat][2] }

      # The NFA without LOOP_ENTER and LOOP_END: each state reached with the
      # least depth `fresh` of the iterations that began since the last
      # character (nil for none) is a copy. LOOP_ENTER sets it, and LOOP_END
      # ends the repetition if its iteration began since then.
      def unfold_loops(states, start)
        index = {}
        out = []
        queue = []
        copy = lambda do |s, fresh|
          index[[s, fresh]] ||= begin
            raise TooLarge if out.size >= @max_states

            out << nil
            queue << [s, fresh, out.size - 1]
            out.size - 1
          end
        end
        root = copy.call(start, nil)
        until queue.empty?
          s, fresh, at = queue.shift
          op, arg, nxt, alt = states[s]
          out[at] =
            case op
            when :code, :set then [op, arg, copy.call(nxt, nil), 0]
            when :split then [op, 0, copy.call(nxt, fresh), copy.call(alt, fresh)]
            when :loop_enter then [:goto, 0, copy.call(nxt, fresh && fresh <= arg ? fresh : arg), 0]
            when :loop_end
              if fresh && fresh <= arg
                [:goto, 0, copy.call(alt, fresh < arg ? fresh : nil), 0]
              else
                [:goto, 0, copy.call(nxt, nil), 0]
              end
            when :match, :fail then [op, 0, 0, 0]
            else [op, arg, copy.call(nxt, fresh), 0]
            end
        end
        compact(out, [root])
      end

      # The states reachable from `roots`, renumbered from them, with the
      # states that only go on (GOTO) skipped: `[states, *roots]`.
      def compact(states, roots)
        target = lambda do |i|
          seen = {}
          while states[i][0] == :goto
            raise Unsupported, 'a loop of no state' if seen[i]

            seen[i] = true
            i = states[i][2]
          end
          i
        end
        index = {}
        order = []
        queue = roots.map { target.call(it) }
        until queue.empty?
          i = queue.shift
          next if index.key?(i)

          index[i] = order.size
          order << i
          successors(states[i]).each { queue << target.call(it) }
        end
        out = order.map do |i|
          op, arg, nxt, alt = states[i]
          succ = successors(states[i])
          [op, arg, succ.empty? ? 0 : index.fetch(target.call(nxt)), succ.size == 2 ? index.fetch(target.call(alt)) : 0]
        end
        [out, *roots.map { index.fetch(target.call(it)) }]
      end

      def successors(state)
        case state[0]
        when :split, :loop_end then [state[2], state[3]]
        when :match, :fail then []
        else [state[2]]
        end
      end

      # The reverse NFA: at each state, a choice of the ways the matching came
      # to it (from the state before it, read backward if it reads a
      # character), and the match at the start; from a choice of the matches.
      def reverse(states, start)
        preds = Array.new(states.size) { [] }
        states.each_with_index { |state, i| successors(state).each { preds[it] << i } }
        @states = Array.new(states.size) { [:goto, 0, 0, 0] }
        states.each_index do |y|
          ways = preds[y].uniq.map do |x|
            op, arg, = states[x]
            CHECKS.include?(op) ? new_state(op, arg, x) : x
          end
          ways << new_state(:match) if y == start
          @states[y][2] = ways.empty? ? new_state(:fail) : choices(ways)
        end
        matches = states.each_index.select { states[it][0] == :match }
        root = matches.empty? ? new_state(:fail) : choices(matches)
        compact(@states, [root])
      end
    end
  end
end
