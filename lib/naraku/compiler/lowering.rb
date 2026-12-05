# frozen_string_literal: true

module Naraku
  class Compiler
    # Lowers the IR to a program of the virtual machine: lays out the blocks,
    # and assembles their operations and terminators into instructions.
    class Lowering # :nodoc:
      # The opcodes and the kinds of the operands, by the names of the
      # instructions (tools/lib/engine_insns.rb).
      OPCODES = Program::INSNS.each_with_index.to_h { |(name, kinds), op| [name, [op, kinds].freeze] }.freeze

      ASSERTION_INSNS = {
        begin_line: :begin_line, end_line: :end_line, begin_string: :begin_string, end_string: :end_string,
        end_string_loose: :end_string_loose, begin_matching: :begin_matching
      }.freeze

      # The most keys of the memo points of a program for each position
      # (`INK_MEMO_MAX_KEYS`).
      MAX_MEMO_KEYS = (1 << 32) - 1

      # The default of the most keys of the memo points for each position of a
      # program that takes a linear time (a limit of compiling, to be in
      # `nk_pattern_limits_t` with the compiler in C): 32 bytes of the memo
      # table for each byte of the string.
      DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR = 256

      # The instructions that push a choice for the matching from the
      # instruction they go to (the others push a choice for a lookaround or
      # an absence operator).
      CHOICES = %i[push split_peek loop_peek loop_set repeat_greedy repeat_lazy].map { OPCODES.fetch(it)[0] }.freeze

      # The table of a choice where each branch may succeed from each byte.
      ALL_WAYS = ([3] * 257).pack('C*').freeze

      # With `optimize: false`, each choice is pushed (no SPLIT_PEEK), and the
      # heads of the loops are before their bodies.
      def initialize(ir, max_linear_memo_keys_per_char: DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR, optimize: true)
        @ir = ir
        @optimize = optimize
        @max_linear_keys = max_linear_memo_keys_per_char
        memo_points = MemoPoints.new(ir)
        @memo_parts = memo_points.points
        @memo_backward = memo_points.backward?(@memo_parts)
        @cached_absences = cached_absences
        # The memo points: `[index of the instruction, block]`.
        @memo = []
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
        nfa = Automaton.new(@ir, enc).to_a
        [enc, @insns.flatten, @ir.strs, @ir.fold_strs, @ir.folds, @ir.sets.map(&:flatten), @ir.group_lists, repeats,
         @ir.num_atomics, @ir.num_looks, @ir.num_absences, @ir.num_captures, memo, prefilter, nfa]
      end

      # The memo points: `[points, parts, keeps, backward]` (see
      # `Naraku::Program.new`). The points beyond the most keys of a program
      # are not memoized.
      #
      # The program keeps the memo table (it takes a linear time, its
      # `linear_time?`) if each instruction that pushes a choice is a memo
      # point, whose keys have no groups, the keys of all the points are at
      # most `max_linear_memo_keys_per_char`, and the pattern has no call,
      # absence operator, back reference nor condition. (With the cache of an
      # absence operator, the nearest ends take a linear time in all, but
      # the ranges from the longest are each tried at each entry.) A point
      # skipped while the iteration of a repetition began at the position is
      # reached from a key of the head of the repetition (after an iteration
      # that was not empty) a number of times bounded by the pattern: the
      # empty iterations in a row are.
      def memo
        points = []
        parts = []
        keys = 0
        linear = linear_constructs?
        @memo.each do |pc, block|
          block_parts, look, captures = @memo_parts[block]
          n = MemoPoints.keys(block_parts, look)
          if n > MAX_MEMO_KEYS - keys
            linear = false
            next
          end

          keys += n
          linear &&= block_parts.none? { it[0] == MemoPoints::GROUP }
          points.push(pc, parts.size / 3, block_parts.size, look && @look_ends.fetch(look), captures)
          parts.concat(block_parts.flatten)
        end
        linear &&= points.size / 5 == @insns.count { CHOICES.include?(it[0]) } && keys <= @max_linear_keys
        [points, parts, linear, @memo_backward]
      end

      private

      # Whether the pattern has no call, absence operator, back reference nor
      # condition.
      def linear_constructs?
        @ir.blocks.none? do |block|
          %i[call absence if_set if_set_level].include?(block.term[0]) ||
            block.ops.any? { it[0].start_with?('back_ref') }
        end
      end

      # The absence operators whose nearest ends are found by the earliest
      # ends of the matches of X from the positions, kept for the search
      # (`ABSENCE_BEGIN_CACHED`), as the keys of a hash: those read forward,
      # not in a subroutine, whose X reads no group (by a back reference or a
      # condition) and makes no call, so that the earliest end from a
      # position depends on nothing else.
      def cached_absences
        forward = {}
        uncached = {}
        @ir.blocks.each do |block|
          term = block.term
          forward[term[1]] = block.region if term[0] == :absence && !term[2]
          next unless %i[call if_set if_set_level].include?(term[0]) || block.ops.any? { it[0].start_with?('back_ref') }

          enclosing(block.region) { uncached[it.data] = true if it.kind == :absence }
        end
        forward.each_with_object({}) do |(index, region), cached|
          subroutine = false
          enclosing(region) { subroutine ||= it.kind == :subroutine }
          cached[index] = true unless uncached[index] || subroutine
        end
      end

      # Yields the region `region` and those that enclose it.
      def enclosing(region)
        while region
          r = @ir.regions[region]
          yield r
          region = r.parent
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
            successors = @char_loops.key?(block) ? [@char_loops[block][1]] : @ir.successors(@ir.blocks[block].term)
            pending.concat(successors.drop(1).reverse)
            block = successors.first
          end
        end
        order
      end

      def emit_block(block)
        @labels[label(block)] = @insns.size
        simplify(block).each { emit_op(it) }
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
          ops = ops.reject.with_index { |op, i| op[0] == :peek && @first_bytes.peek_bits(op[1]).allbits?(after[i]) }
        end
        ops.chunk_while { |a, b| a[0] == :str && b[0] == :str }.map do |run|
          run.size == 1 ? run[0] : [:str, @ir.str(run.map { @ir.strs[it[1]] }.join)]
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
          memo_point(block)
          choose(first, rest, block)
          emit(:jump, label(first))
          i += 1
        end
      end

      # An operation is an instruction of its name, but an assertion.
      def emit_op(op)
        if op[0] == :assert
          emit(ASSERTION_INSNS.fetch(op[1]))
        else
          @look_ends[op[1]] = @insns.size if op[0] == :look_end
          emit(*op)
        end
      end

      def emit_term(term, block)
        if (loop = @char_loops[block])
          set, exit = loop
          memo_point(block)
          emit(:loop_set, set, @ir.str(peek_table(term[1][0], [exit]) || ALL_WAYS))
          return jump(exit, block)
        end

        case term[0]
        when :goto then jump(term[1], block)
        when :split then split(term[1], block)
        when :repeat
          _, index, greedy, body, exit = term
          memo_point(block)
          emit(greedy ? :repeat_greedy : :repeat_lazy, index, label(exit))
          emit(:loop_enter, index)
          raise 'the body of a repetition is not after its head' unless placed_next?(block, body)
        when :repeat_end
          _, index, head, exit = term
          emit(:repeat_end, index, label(head), label(exit))
        when :neg_look
          _, index, body, after = term
          emit(:neg_look_begin, index, label(after))
          jump(body, block)
        when :neg_look_end
          @look_ends[term[1]] = @insns.size
          emit(:neg_look_end, term[1])
        when :if_set
          _, group, yes, no = term
          emit(:jump_if_set, group, label(yes))
          jump(no, block)
        when :if_set_level
          _, group, level, yes, no = term
          emit(:jump_if_set_level, group, level, label(yes))
          jump(no, block)
        when :call
          _, target, after = term
          # The call returns to the next instruction.
          emit(:call, label(target))
          jump(after, block)
        when :return then emit(:return)
        when :absence
          _, index, backward, body, after = term
          emit(@cached_absences.key?(index) ? :absence_begin_cached : :absence_begin, index, label(body))
          emit(backward ? :absence_step_back : :absence_step, index, label(body))
          emit(backward ? :absence_shorter_back : :absence_shorter, index)
          jump(after, block)
        when :absence_end
          _, index, backward = term
          emit(backward ? :absence_matched_back : :absence_matched, index)
        when :match then emit(:match)
        when :fail then emit(:fail)
        else raise ArgumentError, "unknown terminator: #{term[0]}"
        end
      end

      # Moves to `target`, by nothing if it is the next block (or the block
      # where the matching from it goes on, `through`).
      def jump(target, block)
        to = through(target)
        emit(:jump, label(to)) unless placed_next?(block, target) || placed_next?(block, to)
      end

      # The block where the matching from `block` goes on first: past the
      # blocks that only go to another.
      def through(block)
        seen = {}
        while @ir.blocks[block].ops.empty? && @ir.blocks[block].term[0] == :goto && !seen[block]
          seen[block] = true
          block = @ir.blocks[block].term[1]
        end
        block
      end

      # The branches in the order of the priority: pushes a choice of the next
      # branches and goes to the first one. A choice of more than one branch
      # is a stub at the end, which pushes the rest in turn. Two branches
      # whose second one is the next block (the head of a loop after its
      # body) are LOOP_PEEK.
      def split(targets, block)
        case targets.size
        when 0 then emit(:fail)
        when 1 then jump(targets[0], block)
        else
          memo_point(block)
          first, *rest = targets
          if @optimize && rest.size == 1 && !placed_next?(block, first) && placed_next?(block, rest[0])
            emit(:loop_peek, @ir.str(table(block, first, rest) || ALL_WAYS), label(through(first)))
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
        target = rest.size == 1 ? label(through(rest[0])) : stub(rest, block)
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

      # The heads of the loops (but those of LOOP_SET) that are laid out after
      # their bodies: `{head => the first block of the body}`. The body is
      # the branch of the head whose blocks are in the loop.
      def rotated_loops
        @ir.regions.each_with_index.with_object({}) do |(region, index), loops|
          head = region.entry
          next unless region.kind == :loop && !@char_loops.key?(head) && @ir.blocks[head].ops.empty?

          term = @ir.blocks[head].term
          next unless term[0] == :split && term[1].size == 2

          body = term[1].find { in_region?(@ir.blocks[it].region, index) }
          loops[head] = body if body
        end
      end

      def in_region?(region, outer)
        region = @ir.regions[region].parent while region && region != outer
        region == outer
      end

      # The heads of the greedy loops whose iteration reads one character of a
      # set (LOOP_SET), not where the matching moves backward: `{head => [set,
      # exit]}`. LOOP_SET runs again from itself, so the head has no
      # operations.
      def char_loops
        @ir.blocks.each_index.with_object({}) do |head, loops|
          term = @ir.blocks[head].term
          next unless term[0] == :split && term[1].size == 2 && @ir.blocks[head].ops.empty?

          body, exit = term[1]
          ops = @ir.blocks[body].ops
          next unless ops.size == 1 && @ir.blocks[body].term == [:goto, head] && !FirstBytes.backward?(@ir, head)

          set = char_set_of(ops[0])
          loops[head] = [set, exit] if set
        end
      end

      # The set of the characters that an operation reads, if it reads one
      # character, or `nil`.
      def char_set_of(op)
        case op[0]
        when :set then op[1]
        when :any then @ir.set([[0, MAX_CODE]])
        when :any_but_newline then @ir.set([[0, NEWLINE - 1], [NEWLINE + 1, MAX_CODE]])
        when :str
          bytes = @ir.strs[op[1]]
          status, len, code = @enc.next_char(bytes)
          @ir.set([[code, code]]) if status == :valid && len == bytes.bytesize
        end
      end

      # A stub of the choice of `targets`, of the terminator of `block`.
      def stub(targets, block)
        @stubs << [block, targets]
        [:stub, @stubs.size - 1]
      end

      # The next instruction is a memo point if the choice of the terminator
      # of `block` is.
      def memo_point(block)
        @memo << [@insns.size, block] if @memo_parts.key?(block)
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
