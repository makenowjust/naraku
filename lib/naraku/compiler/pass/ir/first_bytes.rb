# frozen_string_literal: true

module Naraku
  class Compiler
    # The bytes, and the end of the string, from which the matching from each
    # block may succeed: from a byte out of the set, it fails. In an atomic
    # group or a lookaround, reaching its end is a success. The sets of the
    # blocks read backward are not those of their positions. By the units, in
    # a scheme of 16 or 32-bit units, a set has the bit of the code of each
    # unit below 0x80, and the bits from 0x80 for any other unit.
    class FirstBytes # :nodoc:
      # @rbs!
      #   %a{kikyo:bits: 257}
      #   type byte_set = Integer
      #
      #   %a{kikyo:fields: fold_str fold}
      #   type folded_str = [usize, usize]

      ALL_BYTES = (1 << 256) - 1 #: byte_set
      END_OF_STRING = 1 << 256 #: byte_set
      ANYTHING = ALL_BYTES | END_OF_STRING #: byte_set

      NEWLINE = 0x0A #: u32

      # @rbs @ir: IR
      # @rbs @sets: Hash[usize, byte_set]
      # @rbs @fold_strs: Hash[folded_str, byte_set]
      # @rbs @peeks: Hash[usize, byte_set]
      # @rbs @bits: FirstByteSets
      # @rbs @entries: Array[byte_set]
      # @rbs @after_looks: Array[byte_set]
      # @rbs @changed: bool
      # @rbs @units: bool

      #: (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, bool units) -> void
      def initialize(ir, enc, encoding_cache, units)
        @ir = ir
        @units = units
        @sets = {}
        @fold_strs = {}
        @peeks = {}
        @bits = FirstByteSets.new(enc, CaseFolds.new(enc, encoding_cache), units)
        @entries = Array.new(ir.blocks.size, 0)
        @after_looks = Array.new(ir.num_looks, 0)
        @changed = false
        solve
      end

      #: (usize block) -> byte_set
      def [](block) = @entries[block]

      #: (usize block) -> Array[byte_set]
      def after_ops(block)
        ops = @ir.blocks[block].ops
        values = Array.new(ops.size, 0) #: Array[byte_set]
        value = after_term(@ir.blocks[block].term)
        ops.size.times do |k|
          i = ops.size - 1 - k
          values[i] = value
          value = before_op(ops[i], value)
        end
        values
      end

      #: (usize str) -> byte_set
      def peek_bits(str)
        @peeks[str] ||= FirstByteSets.table_bits(@ir.strs[str])
      end

      #: (C::Encoding enc) -> bool
      def self.units?(enc)
        case C.encoding_t(enc)[:scheme]
        when C::SCHEME_UTF_16LE, C::SCHEME_UTF_16BE, C::SCHEME_WTF_16LE, C::SCHEME_WTF_16BE, C::SCHEME_UTF_32LE,
             C::SCHEME_UTF_32BE
          true
        else false
        end
      end

      #: (IR ir, usize block) -> bool
      def self.backward?(ir, block)
        region = ir.blocks[block].region
        while region
          kind = ir.regions[region].kind
          return true if kind.is_a?(IR::LookaroundRegion) && ir.looks[kind.look][2]
          return true if kind.is_a?(IR::SubroutineRegion) && kind.backward

          region = ir.regions[region].parent
        end
        false
      end

      private

      #: () -> void
      def solve
        loop do
          @changed = false
          n = @ir.blocks.size
          n.times do |k|
            i = n - 1 - k
            value = transfer(i)
            next if value == @entries[i]

            @entries[i] = value
            @changed = true
          end
          break unless @changed
        end
      end

      #: (usize block) -> byte_set
      def transfer(block)
        ops = @ir.blocks[block].ops
        value = after_term(@ir.blocks[block].term)
        ops.size.times { |k| value = before_op(ops[ops.size - 1 - k], value) }
        value
      end

      #: (IR::term? term) -> byte_set
      def after_term(term)
        case term
        when IR::Goto then @entries[term.block]
        when IR::Call then @entries[term.target]
        when IR::Split then entries_of(term.blocks)
        when IR::Repeat then @entries[term.body] | @entries[term.exit]
        when IR::RepeatEnd then @entries[term.head] | @entries[term.exit]
        when IR::IfSet, IR::IfSetLevel then @entries[term.yes] | @entries[term.no]
        when IR::NegLook, IR::ShortestMatch then @entries[term.after]
        when IR::Fail then 0
        else ANYTHING
        end
      end

      #: (Array[usize] blocks) -> byte_set
      def entries_of(blocks)
        value = 0 #: byte_set
        blocks.each { value |= @entries[it] }
        value
      end

      #: (IR::op op, byte_set value) -> byte_set
      def before_op(op, value)
        case op
        when IR::Str then @bits.str(@ir.strs[op.str])
        when IR::CharSet then @sets[op.set] ||= @bits.set(@ir.sets[op.set])
        when IR::StrFold then @fold_strs[[op.fold_str, op.fold]] ||= fold_first_bytes(op.fold_str, op.fold)
        when IR::Any, IR::GraphemeCluster then ALL_BYTES
        when IR::AnyButNewline then @bits.any_but_newline
        when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack, IR::BackRefLevel, IR::BackRefLevelBack,
             IR::BackRefLevelFold, IR::BackRefLevelFoldBack, IR::StrBack, IR::CharSetBack, IR::AnyBack,
             IR::AnyButNewlineBack, IR::GraphemeClusterBack, IR::StrFoldBack, IR::AtomicEnd
          ANYTHING
        when IR::LookEnd then end_look(op.look, value)
        when IR::Peek then @units ? value : value & peek_bits(op.table)
        when IR::LookBegin then @ir.looks[op.look][2] ? @after_looks[op.look] : value & @after_looks[op.look]
        else value
        end
      end

      #: (usize look, byte_set value) -> byte_set
      def end_look(look, value)
        after = @after_looks[look] | value
        if after != @after_looks[look]
          @after_looks[look] = after
          @changed = true
        end
        ANYTHING
      end

      #: (usize fold_str, usize fold) -> byte_set
      def fold_first_bytes(fold_str, fold)
        charset_mode, case_fold = @ir.case_fold_of(fold)
        @bits.fold_str(@ir.fold_strs[fold_str], charset_mode, case_fold)
      end
    end
  end
end
