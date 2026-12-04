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

      def initialize(ir)
        @ir = ir
        @memo_parts = MemoPoints.new(ir).points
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

      # The arguments of `Naraku::Program.new` for `enc`.
      def lower(enc)
        @layout = layout
        @position = @layout.each_with_index.to_h
        @layout.each { emit_block(it) }
        emit_stubs
        @fixups.each { |at, i, target| @insns[at][i] = @labels.fetch(target) }
        repeats = @ir.repeats.flatten
        [enc, @insns.flatten, @ir.strs, @ir.fold_strs, @ir.folds, @ir.sets.map(&:flatten), @ir.group_lists, repeats,
         @ir.num_atomics, @ir.num_looks, @ir.num_absences, @ir.num_captures, memo]
      end

      # The memo points: `[points, parts, keeps]` (see `Naraku::Program.new`).
      # The points beyond the most keys of a program are not memoized.
      def memo
        points = []
        parts = []
        keys = 0
        @memo.each do |pc, block|
          block_parts, look, captures = @memo_parts[block]
          n = MemoPoints.keys(block_parts, look)
          next if n > MAX_MEMO_KEYS - keys

          keys += n
          points.push(pc, parts.size / 3, block_parts.size, look && @look_ends.fetch(look), captures)
          parts.concat(block_parts.flatten)
        end
        [points, parts, false]
      end

      private

      # The order of the blocks: each one is followed, if it can be, by the
      # block it goes to first (the first branch, the body of a repetition,
      # which must follow its head).
      def layout
        order = []
        placed = {}
        pending = [0]
        until pending.empty?
          block = pending.pop
          while block && !placed[block]
            placed[block] = true
            order << block
            successors = successors(@ir.blocks[block].term)
            pending.concat(successors.drop(1).reverse)
            block = successors.first
          end
        end
        order
      end

      def successors(term)
        case term[0]
        when :goto then [term[1]]
        when :split then term[1]
        when :repeat then [term[3], term[4]]
        # The exit, or the block where the matching goes on when the group is
        # not set, first.
        when :repeat_end, :if_set then [term[3], term[2]]
        # The same, and the block after an absence operator, then its X.
        when :if_set_level, :absence then [term[4], term[3]]
        when :neg_look then [term[2], term[3]]
        # The block after the call, then the subroutine.
        when :call then [term[2], term[1]]
        else []
        end
      end

      def emit_block(block)
        @labels[label(block)] = @insns.size
        @ir.blocks[block].ops.each { emit_op(it) }
        emit_term(@ir.blocks[block].term, block)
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
          emit(:push, rest.size == 1 ? label(rest[0]) : stub(rest, block))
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
          emit(:absence_begin, index, label(body))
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

      # Moves to `target`, by nothing if it is the next block.
      def jump(target, block)
        emit(:jump, label(target)) unless placed_next?(block, target)
      end

      # The branches in the order of the priority: pushes a choice of the next
      # branches and goes to the first one. A choice of more than one branch
      # is a stub at the end, which pushes the rest in turn.
      def split(targets, block)
        case targets.size
        when 0 then emit(:fail)
        when 1 then jump(targets[0], block)
        else
          rest = targets.drop(1)
          memo_point(block)
          emit(:push, rest.size == 1 ? label(rest[0]) : stub(rest, block))
          jump(targets[0], block)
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
