# frozen_string_literal: true

module Naraku
  class Compiler
    # Lowers the IR to a program of the virtual machine: lays out the blocks,
    # and assembles their operations and terminators into instructions.
    class Lowering # :nodoc:
      # The opcodes and the kinds of the operands, by the names of the
      # instructions (tools/lib/engine_insns.rb).
      OPCODES = Program::INSNS.each_with_index.to_h { |(name, kinds), op| [name, [op, kinds].freeze] }.freeze

      # The kinds of the states of an NFA (`ink_nfa_op_t`), by their names.
      NFA_OPS = Program::NFA_OPS.each_with_index.to_h.freeze

      ASSERTION_INSNS = {
        begin_line: :begin_line, end_line: :end_line, begin_string: :begin_string, end_string: :end_string,
        end_string_loose: :end_string_loose, begin_matching: :begin_matching
      }.freeze

      # The most keys of the memo locations of a program for each position
      # (`INK_MEMO_MAX_KEYS`).
      MAX_MEMO_KEYS = (1 << 32) - 1

      # The default of the most keys of the memo locations for each position
      # of a program memoized so that `linear_time?` is true (a limit of
      # compiling, to be in `nk_pattern_limits_t` with the compiler in C): 64
      # bytes of the memo table for each byte of the string. A key is a bit
      # for each position (see `MemoLocations.keys`).
      DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR = 512

      # The table of a choice where each branch may succeed from each byte.
      ALL_WAYS = ([3] * 257).pack('C*').freeze

      # With `optimize: false`, each choice is pushed (no SPLIT_PEEK), and the
      # heads of the loops are before their bodies. `max_nfa_size` is the
      # limit of the size of the NFA (`max_nfa_size` of `nk_pattern_limits_t`).
      def initialize(ir, max_linear_memo_keys_per_char: DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR,
                     max_nfa_size: Parser::DEFAULT_MAX_NFA_SIZE, optimize: true)
        @ir = ir
        @optimize = optimize
        @max_linear_keys = max_linear_memo_keys_per_char
        @max_nfa_size = max_nfa_size
        memo_locations = MemoLocations.new(ir)
        @memo_places = memo_locations.places
        @memo_deps = memo_locations.locations
        @memo_backward = memo_locations.backward?(@memo_deps)
        # The memo locations memoized: `[index of the instruction, block]`;
        # the number of the memo locations laid out, memoized or not; and the
        # block laid out while its memo location is not placed (at the
        # instruction of the head of a loop that begins it).
        @memo = []
        @places = 0
        @location = nil
        # The instruction at the end of each lookaround.
        @look_ends = {}
        @insns = []
        # The instructions whose operands are blocks, fixed when the blocks
        # are placed: `[index of the instruction, index of the operand, block]`.
        @fixups = []
        # The instructions where the blocks (`[:block, index]`) and the stubs
        # (`[:stub, index]`) begin.
        @labels = {}
        @stubs = []
      end

      # Whether the program of the last `lower` has no NFA because it would be
      # larger than its limit (see `Automaton#too_large?`).
      def nfa_too_large? = @nfa_too_large

      # The prefilter that rules nothing out (see `Prefilter#to_a`).
      def no_prefilter
        no_bound = Program::PREFILTER_NO_BOUND
        [Program::PREFILTER_NONE, 0, 0, 0, 0, 0, 0, 0, 0, no_bound]
      end

      # The arguments of `Naraku::Program.new` for `enc`.
      def lower(enc)
        @enc = enc
        @first_bytes = FirstBytes.new(@ir, enc) if @optimize
        @char_loops = @first_bytes ? char_loops : {}
        @rotated = @optimize ? rotated_loops : {}
        @layout = layout
        @position = @layout.each_with_index.to_h
        @layout.each { emit_block(it) }
        emit_stubs
        @fixups.each { |at, i, target| @insns[at][i] = @labels.fetch(target) }
        repeats = @ir.repeats.flatten
        prefilter = @first_bytes ? Prefilter.new(@ir, enc, @first_bytes).to_a : no_prefilter
        # The NFA may add sets to the IR.
        automaton = Automaton.new(@ir, enc, @max_nfa_size / Program::NFA_STATE_SIZE)
        nfa = automaton.to_a
        @nfa_too_large = automaton.too_large?
        @absences = @ir.num_shortest_matches.positive? ? encode_absences(automaton.absences) : nil
        [enc, @insns.flatten, @ir.strs, @ir.fold_strs, @ir.folds, @ir.sets.map(&:flatten), @ir.group_lists, repeats,
         @ir.num_atomics, @ir.num_looks, @ir.num_shortest_matches, @ir.num_captures, memo, prefilter, nfa && encode_nfa(nfa)]
      end

      # The memo locations: `[locations, deps, linear, backward, absences]`
      # (see `Naraku::Program.new`), with how the matching finds the nearest
      # ends of the shortest matches of the absence operators while it uses
      # the memo table (`Automaton#absences`, or nil for none). The locations
      # beyond the most keys of a program are not memoized.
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
      def memo
        locations = []
        deps = []
        keys = 0
        linear = linear_constructs?
        @memo.each do |pc, block|
          block_deps, look, captures = @memo_deps[block]
          n = MemoLocations.keys(block_deps, look, @ir.repeats)
          if n > MAX_MEMO_KEYS - keys
            linear = false
            next
          end

          keys += n
          linear &&= block_deps.none? { it[0] == MemoLocations::GROUP }
          locations.push(pc, deps.size / 3, block_deps.size, look && @look_ends.fetch(look), captures)
          deps.concat(block_deps.flatten)
        end
        linear &&= locations.size / 5 == @places && keys <= @max_linear_keys
        [locations, deps, linear, @memo_backward, @absences]
      end

      private

      # The NFA of `Automaton#to_a` as `Naraku::Program.new` takes it: the
      # states each `[op, arg, next, alt]` in a row, `op` the index of its kind
      # in `Program::NFA_OPS`.
      def encode_nfa(nfa)
        states, start, search_start, reverse_states, reverse_start, alphabet = nfa
        [encode_states(states), start, search_start, encode_states(reverse_states), reverse_start, alphabet]
      end

      # The automata of `Automaton#absences` as `Naraku::Program.new` takes
      # them: the flags and the starts of each absence operator in a row, and
      # the states as `encode_nfa` has them.
      def encode_absences(absences)
        flags_and_starts, forward_states, backward_states, alphabet = absences
        [flags_and_starts.flatten, encode_states(forward_states), encode_states(backward_states), alphabet]
      end

      def encode_states(states) = states.flat_map { |op, arg, nxt, alt| [NFA_OPS.fetch(op), arg, nxt, alt] }

      # Whether the pattern has no call, absence operator, back reference nor
      # condition with a level.
      def linear_constructs?
        @ir.blocks.none? do |block|
          [IR::Call, IR::ShortestMatch, IR::IfSetLevel].include?(block.term.class) ||
            block.ops.any? { IR::BACK_REFS.include?(it.class) }
        end
      end

      # The order of the blocks: each one is followed, if it can be, by the
      # block it goes to first (the first branch, the body of a repetition,
      # which must follow its head). The head of a loop of `@rotated` waits
      # for the block that goes back to it, so that each iteration goes on to
      # the head with no jump; the matching enters the loop with a jump to it.
      def layout
        order = []
        placed = {}
        waiting = {}
        pending = [0]
        until pending.empty?
          block = pending.pop
          while block && !placed[block]
            if (body = @rotated[block]) && !waiting[block]
              waiting[block] = true
              pending << block
              block = body
              next
            end

            placed[block] = true
            order << block
            # A loop of a character is its head: its iteration is not placed.
            successors = @char_loops.key?(block) ? [@char_loops[block][2]] : @ir.successors(@ir.blocks[block].term)
            pending.concat(successors.drop(1).reverse)
            block = successors.first
          end
        end
        order
      end

      # A block with a memo location begins with it: the instruction of the
      # head of a loop that visits the memo table (LOOP_SET, LOOP_PEEK,
      # REPEAT_GREEDY or REPEAT_LAZY) if the block begins with one, MEMO
      # otherwise (if the location is memoized).
      def emit_block(block)
        @labels[label(block)] = @insns.size
        ops = simplify(block)
        @location = @memo_places.key?(block) ? block : nil
        if @location
          @places += 1
          in_head = ops.empty? && loop_head?(block)
          emit(:memo) if !in_head && memo_location
        end
        ops.each { emit_op(it) }
        emit_term(@ir.blocks[block].term, block)
      end

      # The operations of `block`, with the optimizations without the PEEKs
      # that tell nothing (the matching after them fails from each byte they
      # fail at; not where the matching moves backward), and with the strings
      # next to each other made one.
      def simplify(block)
        ops = @ir.blocks[block].ops
        return ops unless @first_bytes

        unless FirstBytes.backward?(@ir, block)
          after = @first_bytes.after_ops(block)
          ops = ops.reject.with_index do |op, i|
            op.is_a?(IR::Peek) && @first_bytes.peek_bits(op.table).allbits?(after[i])
          end
        end
        ops.chunk_while { |a, b| a.is_a?(IR::Str) && b.is_a?(IR::Str) }.map do |run|
          run.size == 1 ? run[0] : IR::Str.new(str: @ir.str(run.map { @ir.strs[it.str] }.join))
        end
      end

      # The stubs of the choices of more than one branch, after the blocks:
      # each pushes a choice of the branches after its first, and goes to its
      # first.
      def emit_stubs
        i = 0
        while i < @stubs.size
          block, (first, *rest) = @stubs[i]
          @labels[[:stub, i]] = @insns.size
          choose(first, rest, block)
          emit(:jump, label(first))
          i += 1
        end
      end

      # An operation is the instruction of its kind with its fields, but an
      # assertion, which is the instruction of the assertion.
      def emit_op(op)
        case op
        when IR::Assert then emit(ASSERTION_INSNS.fetch(op.assertion))
        when IR::LookEnd
          @look_ends[op.look] = @insns.size
          emit(:look_end, op.look)
        else emit(op.kind, *op.to_h.values)
        end
      end

      def emit_term(term, block)
        if (loop = @char_loops[block])
          name, operand, exit = loop
          memo_location
          emit(name, operand, @ir.str(peek_table(term.blocks[0], [exit]) || ALL_WAYS))
          return jump(exit, block)
        end

        case term
        when IR::Goto then jump(term.block, block)
        when IR::Split then split(term.blocks, block)
        when IR::Repeat
          memo_location
          emit(term.greedy ? :repeat_greedy : :repeat_lazy, term.repeat, label(term.exit))
          emit(:loop_enter, term.repeat)
          raise 'the body of a repetition is not after its head' unless placed_next?(block, term.body)
        when IR::RepeatEnd then emit(:repeat_end, term.repeat, label(term.head), label(term.exit))
        when IR::NegLook
          emit(:neg_look_begin, term.look, label(term.after))
          jump(term.body, block)
        when IR::NegLookEnd
          @look_ends[term.look] = @insns.size
          emit(:neg_look_end, term.look)
        when IR::IfSet
          emit(:jump_if_set, term.group, label(term.yes))
          jump(term.no, block)
        when IR::IfSetLevel
          emit(:jump_if_set_level, term.group, term.level, label(term.yes))
          jump(term.no, block)
        when IR::Call
          # The call returns to the next instruction.
          emit(:call, label(term.target))
          jump(term.after, block)
        when IR::Return then emit(:return)
        when IR::ShortestMatch
          emit(:shortest_match_begin, term.shortest_match, label(term.after))
          jump(term.body, block)
        when IR::ShortestMatchEnd then emit(:shortest_match_end, term.shortest_match)
        when IR::Match then emit(:match)
        when IR::Fail then emit(:fail)
        else raise ArgumentError, "unknown terminator: #{term.kind}"
        end
      end

      # Moves to `target`, by nothing if it is the next block (or the block
      # where the matching from it goes on, `IR#through`).
      def jump(target, block)
        to = @ir.through(target)
        emit(:jump, label(to)) unless placed_next?(block, target) || placed_next?(block, to)
      end

      # The branches in the order of the priority: pushes a choice of the next
      # branches and goes to the first one. A choice of more than one branch
      # is a stub at the end, which pushes the rest in turn. Two branches
      # whose second one is the next block (the head of a loop after its
      # body) are LOOP_PEEK, at the memo location of `block`.
      def split(targets, block)
        case targets.size
        when 0 then emit(:fail)
        when 1 then jump(targets[0], block)
        else
          first, *rest = targets
          if @location == block && loop_peek?(block, targets)
            memo_location
            emit(:loop_peek, @ir.str(table(block, first, rest) || ALL_WAYS), label(@ir.through(first)))
          else
            choose(first, rest, block)
            jump(first, block)
          end
        end
      end

      # The choice of the branches `rest` (the next instruction goes to
      # `first`): pushed, or by the byte at the position (SPLIT_PEEK) if the
      # first bytes of the branches tell more than that both may succeed
      # (not where the matching moves backward).
      def choose(first, rest, block)
        target = rest.size == 1 ? label(@ir.through(rest[0])) : stub(rest, block)
        table = table(block, first, rest)
        table ? emit(:split_peek, @ir.str(table), target) : emit(:push, target)
      end

      # The table of the choice of the terminator of `block`, if it tells more
      # than that both may succeed (not where the matching moves backward).
      def table(block, first, rest)
        @first_bytes && !FirstBytes.backward?(@ir, block) && peek_table(first, rest)
      end

      # The table of SPLIT_PEEK (`INK_PEEK_SIZE` bytes) of the branches `first`
      # (bit 0) and `rest` (bit 1), or `nil` if both may succeed from each.
      def peek_table(first, rest)
        a = @first_bytes[first]
        b = rest.reduce(0) { |acc, t| acc | @first_bytes[t] }
        return nil if (a & b) == FirstBytes::ANYTHING

        (0..256).map { |i| a[i] | (b[i] << 1) }.pack('C*')
      end

      # The heads of the loops (but the loops of a character) that are laid
      # out after their bodies: `{head => the first block of the body}`. The
      # body is the branch of the head whose blocks are in the loop.
      def rotated_loops
        @ir.regions.each_with_index.with_object({}) do |(region, index), loops|
          head = region.entry
          next unless region.kind.is_a?(IR::LoopRegion) && !@char_loops.key?(head) && @ir.blocks[head].ops.empty?

          term = @ir.blocks[head].term
          next unless term.is_a?(IR::Split) && term.blocks.size == 2

          body = term.blocks.find { in_region?(@ir.blocks[it].region, index) }
          loops[head] = body if body
        end
      end

      def in_region?(region, outer)
        region = @ir.regions[region].parent while region && region != outer
        region == outer
      end

      # The heads of the greedy loops of a character, not where the matching
      # moves backward: `{head => [instruction, operand, exit]}`. A loop whose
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
      def char_loops
        @ir.blocks.each_index.with_object({}) do |head, loops|
          term = @ir.blocks[head].term
          next unless term.is_a?(IR::Split) && term.blocks.size == 2 && @ir.blocks[head].ops.empty?

          body, exit = term.blocks
          back = @ir.blocks[body].term
          next unless back.is_a?(IR::Goto) && back.block == head && !FirstBytes.backward?(@ir, head)

          loop = char_loop(@ir.blocks[body].ops)
          loops[head] = [*loop, exit] if loop
        end
      end

      # The instruction of a loop whose iteration has the operations `ops`,
      # and its operand, or `nil`.
      def char_loop(ops)
        if ops.size == 1
          set = char_set_of(ops[0])
          set && [:loop_set, set]
        elsif ops.size == 2 && ops[0].is_a?(IR::Any) && ops[1].is_a?(IR::BeforeShortestMatch)
          [:loop_before_shortest_match, ops[1].shortest_match]
        end
      end

      # The set of the characters that an operation reads, if it reads one
      # character, or `nil`.
      def char_set_of(op)
        case op
        when IR::CharSet then op.set
        when IR::Any then @ir.set([[0, MAX_CODE]])
        when IR::AnyButNewline then @ir.set([[0, NEWLINE - 1], [NEWLINE + 1, MAX_CODE]])
        when IR::Str
          bytes = @ir.strs[op.str]
          status, len, code = @enc.next_char(bytes)
          @ir.set([[code, code]]) if status == :valid && len == bytes.bytesize
        end
      end

      # A stub of the choice of `targets`, of the terminator of `block`.
      def stub(targets, block)
        @stubs << [block, targets]
        [:stub, @stubs.size - 1]
      end

      # Whether the first instruction of the terminator of `block` is that of
      # the head of a loop, which visits the memo table: LOOP_SET,
      # REPEAT_GREEDY, REPEAT_LAZY or LOOP_PEEK.
      def loop_head?(block)
        term = @ir.blocks[block].term
        @char_loops.key?(block) || term.is_a?(IR::Repeat) || (term.is_a?(IR::Split) && loop_peek?(block, term.blocks))
      end

      # Whether the choice of `targets` of the terminator of `block` may be
      # LOOP_PEEK: two branches, whose second one is the next block.
      def loop_peek?(block, targets)
        @optimize && targets.size == 2 && !placed_next?(block, targets[0]) && placed_next?(block, targets[1])
      end

      # The next instruction is the memo location of the block laid out, if
      # it has one not placed yet, and it is memoized (whether it is).
      def memo_location
        memoized = @location && @memo_deps.key?(@location)
        @memo << [@insns.size, @location] if memoized
        @location = nil
        memoized
      end

      # Whether `target` comes right after `block` in the layout.
      def placed_next?(block, target) = @layout[@position.fetch(block) + 1] == target

      def label(block) = [:block, block]

      def emit(name, *operands)
        op, kinds = OPCODES.fetch(name) { raise ArgumentError, "unknown instruction: #{name}" }
        raise ArgumentError, "#{name} takes #{kinds.size} operands" unless operands.size == kinds.size

        insn = [op, 0, 0, 0]
        operands.each_with_index do |operand, i|
          if operand.is_a?(Array)
            @fixups << [@insns.size, i + 1, operand]
          else
            insn[i + 1] = operand
          end
        end
        @insns << insn
      end
    end
  end
end
