# frozen_string_literal: true

module Naraku
  class Compiler
    # The bytes from which the matching from each block may succeed: for each
    # block, the bytes at the position where the matching enters it from which
    # it may succeed, and whether it may at the end of the string, as the bits
    # of an integer (bit 256 for the end of the string). It is a backward
    # analysis of the flow of the blocks, to the least fixed point. The sets
    # are larger than the true ones: from a byte out of the set of a block, the
    # matching from it fails.
    #
    # The matching from a block in an atomic group or a lookaround succeeds
    # where it reaches its end: the atomic group takes the first way its
    # contents reach the end, whatever the matching after it does, and so
    # does a lookaround.
    #
    # An operation that reads a character forward makes the set the first
    # bytes of the characters it may read (for a string under `i`, those of
    # the characters whose case foldings begin its case folding). One that
    # reads backward, a back reference, and the ends of the structures where
    # the matching succeeds (`match`, the end of an atomic group, of a
    # positive lookaround, of a subroutine, of the contents of a negative
    # lookaround and of a shortest match) make it all the bytes and the end;
    # the other operations let the set after them through. Before a positive
    # lookahead, the set is those of its contents and of the matching after
    # it, both (it moves back to the position); before a lookbehind, the set
    # after it. The sets are not those of the position in the contents of a
    # lookbehind, nor in a subroutine read backward, where the matching moves
    # backward.
    class FirstBytes # :nodoc:
      ALL_BYTES = (1 << 256) - 1
      END_OF_STRING = 1 << 256
      ANYTHING = ALL_BYTES | END_OF_STRING

      BACKWARD_READS = [
        IR::StrBack, IR::CharSetBack, IR::AnyBack, IR::AnyButNewlineBack, IR::GraphemeClusterBack, IR::StrFoldBack,
        IR::BackRefBack, IR::BackRefFoldBack, IR::BackRefLevelBack, IR::BackRefLevelFoldBack
      ].freeze

      BACK_REFS = [IR::BackRef, IR::BackRefFold, IR::BackRefLevel, IR::BackRefLevelFold].freeze

      # The codes of UTF-8 by the length of their sequences: the first and the
      # last code, the bits of the first byte, and the shift of the code to
      # its first byte.
      UTF_8_LENGTHS = [[0, 0x7F, 0, 0], [0x80, 0x7FF, 0xC0, 6], [0x800, 0xFFFF, 0xE0, 12],
                       [0x10000, 0x10FFFF, 0xF0, 18]].freeze

      def initialize(ir, enc)
        @ir = ir
        @enc = enc
        @sets = {}
        @fold_strs = {}
        @case_folds = CaseFolds.new(enc)
        @entries = Array.new(ir.blocks.size, 0)
        # The set after the end of each positive lookaround.
        @after_looks = Array.new(ir.num_looks, 0)
        solve
      end

      # The set of the entry of the block `block`.
      def [](block) = @entries[block]

      # The sets after each operation of the block `block`.
      def after_ops(block)
        b = @ir.blocks[block]
        value = after_term(b.term)
        (b.ops.size - 1).downto(0).with_object(Array.new(b.ops.size)) do |i, values|
          values[i] = value
          value = before_op(b.ops[i], value)
        end
      end

      # The bytes (and the end) whose entries of the table of PEEK `str` have
      # the bit 0.
      def peek_bits(str)
        @peeks ||= {}
        @peeks[str] ||= @ir.strs[str].bytes.each_with_index.sum { |entry, i| (entry & 1) << i }
      end

      # Whether the matching at the terminator of `block` moves backward: in a
      # lookbehind, or in a subroutine read backward.
      def self.backward?(ir, block)
        region = ir.blocks[block].region
        while region
          r = ir.regions[region]
          return true if r.kind.is_a?(IR::LookaroundRegion) && ir.looks[r.kind.look][2]
          return true if r.kind.is_a?(IR::SubroutineRegion) && r.kind.backward

          region = r.parent
        end
        false
      end

      private

      # The blocks in turn from the last (most go to the blocks after them),
      # until no set grows.
      def solve
        loop do
          @changed = false
          (@ir.blocks.size - 1).downto(0) do |i|
            value = transfer(@ir.blocks[i])
            next if value == @entries[i]

            @entries[i] = value
            @changed = true
          end
          break unless @changed
        end
      end

      def transfer(block)
        value = after_term(block.term)
        block.ops.reverse_each { value = before_op(it, value) }
        value
      end

      def after_term(term)
        case term
        when IR::Goto then @entries[term.block]
        when IR::Call then @entries[term.target]
        when IR::Split then term.blocks.reduce(0) { |acc, b| acc | @entries[b] }
        when IR::Repeat then @entries[term.body] | @entries[term.exit]
        when IR::RepeatEnd then @entries[term.head] | @entries[term.exit]
        when IR::IfSet, IR::IfSetLevel then @entries[term.yes] | @entries[term.no]
        when IR::NegLook, IR::ShortestMatch then @entries[term.after]
        when IR::Fail then 0
        else ANYTHING
        end
      end

      def before_op(op, value)
        case op
        when IR::Str then 1 << @ir.strs[op.str].getbyte(0)
        when IR::CharSet then @sets[op.set] ||= first_bytes(@ir.sets[op.set])
        when IR::StrFold then @fold_strs[[op.fold_str, op.fold]] ||= fold_first_bytes(op.fold_str, op.fold)
        when IR::Any, IR::GraphemeCluster then ALL_BYTES
        when IR::AnyButNewline then @enc.ascii_compatible? ? ALL_BYTES & ~(1 << NEWLINE) : ALL_BYTES
        when *BACK_REFS, *BACKWARD_READS, IR::AtomicEnd then ANYTHING
        when IR::LookEnd then end_look(op.look, value)
        when IR::Peek then value & peek_bits(op.table)
        when IR::LookBegin
          after = @after_looks[op.look]
          @ir.looks[op.look][2] ? after : value & after
        else value
        end
      end

      def end_look(look, value)
        after = @after_looks[look] | value
        if after != @after_looks[look]
          @after_looks[look] = after
          @changed = true
        end
        ANYTHING
      end

      # The first bytes of the characters that the string after the case
      # folding `fold_str` by the case folding `fold` (of the IR) may begin
      # with: those whose case foldings are a part of it from its beginning.
      def fold_first_bytes(fold_str, fold)
        codes = @ir.fold_strs[fold_str]
        mode, *case_fold = @ir.folds[fold]
        case_fold = CaseFold.from_ext(*case_fold)
        mode = Encoding::MODES.key(mode)
        chars = (1..[codes.size, Encoding::MAX_FOLD_LEN].min).flat_map do |n|
          @case_folds.folding_to(codes[0, n], case_fold, mode)
        end
        first_bytes(CodeRanges.normalize(chars.uniq.map { [it, it] }))
      end

      # The first bytes of the characters of the set of the code ranges
      # `ranges`. An invalid byte sequence is read as the code 0.
      def first_bytes(ranges)
        bytes = @enc.scheme == :utf_8 ? utf_8_first_bytes(ranges) : ascii_first_bytes(ranges) # rubocop:disable Naming/VariableNumber
        return ALL_BYTES unless bytes

        invalid = ranges.any? { |first, _| first.zero? }
        invalid ? bytes | byte_range(0x80, 0xFF) : bytes
      end

      def utf_8_first_bytes(ranges)
        ranges.reduce(0) do |acc, (first, last)|
          UTF_8_LENGTHS.reduce(acc) do |bits, (lo, hi, lead, shift)|
            a = [first, lo].max
            b = [last, hi].min
            a > b ? bits : bits | byte_range(lead | (a >> shift), lead | (b >> shift))
          end
        end
      end

      # In an encoding compatible with ASCII, a byte of ASCII is its
      # character; any other character begins with a byte out of it. Nothing
      # is known of the bytes of the other encodings (`nil`).
      def ascii_first_bytes(ranges)
        return nil unless @enc.ascii_compatible?

        bytes = ranges.reduce(0) { |acc, (first, last)| first > 0x7F ? acc : acc | byte_range(first, [last, 0x7F].min) }
        ranges.any? { |_, last| last > 0x7F } ? bytes | byte_range(0x80, 0xFF) : bytes
      end

      def byte_range(first, last) = ((1 << (last - first + 1)) - 1) << first
    end
  end
end
