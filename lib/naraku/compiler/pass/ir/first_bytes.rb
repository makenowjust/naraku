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
      #   %a{bits: 257}
      #   type byte_set = Integer
      #
      #   %a{fields: fold_str fold}
      #   type folded_str = [usize, usize]

      ALL_BYTES = (1 << 256) - 1 #: byte_set
      END_OF_STRING = 1 << 256 #: byte_set
      ANYTHING = ALL_BYTES | END_OF_STRING #: byte_set

      NEWLINE = 0x0A #: u32

      MAX_UTF_8_CODE = 0x10FFFF #: u32
      MIN_LEAD_BYTE = 0xC2 #: u32

      # @rbs @ir: IR
      # @rbs @enc: C::Encoding
      # @rbs @sets: Hash[usize, byte_set]
      # @rbs @fold_strs: Hash[folded_str, byte_set]
      # @rbs @peeks: Hash[usize, byte_set]
      # @rbs @case_folds: CaseFolds
      # @rbs @entries: Array[byte_set]
      # @rbs @after_looks: Array[byte_set]
      # @rbs @changed: bool
      # @rbs @units: bool

      #: (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, bool units) -> void
      def initialize(ir, enc, encoding_cache, units)
        @ir = ir
        @enc = enc
        @units = units
        @sets = {}
        @fold_strs = {}
        @peeks = {}
        @case_folds = CaseFolds.new(enc, encoding_cache)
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
        @peeks[str] ||= table_bits(@ir.strs[str])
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
        when IR::Str then @units ? unit_bits(@ir.strs[op.str]) : 1 << @ir.strs[op.str].getbyte(0)
        when IR::CharSet then @sets[op.set] ||= first_bytes(@ir.sets[op.set])
        when IR::StrFold then @fold_strs[[op.fold_str, op.fold]] ||= fold_first_bytes(op.fold_str, op.fold)
        when IR::Any, IR::GraphemeCluster then ALL_BYTES
        when IR::AnyButNewline then @units || ascii_compatible? ? ALL_BYTES ^ (1 << NEWLINE) : ALL_BYTES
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

      #: (String table) -> byte_set
      def table_bits(table)
        bits = 0 #: byte_set
        table.bytesize.times { |i| bits |= 1 << i if table.getbyte(i).odd? }
        bits
      end

      #: (usize fold_str, usize fold) -> byte_set
      def fold_first_bytes(fold_str, fold)
        codes = @ir.fold_strs[fold_str]
        charset_mode, case_fold = @ir.case_fold_of(fold)
        chars = [] #: Array[u32]
        [codes.size, C::MAX_FOLD_LEN].min.times do |i|
          @case_folds.folding_to(codes[0, i + 1], case_fold, charset_mode).each { chars << it }
        end
        ranges = [] #: Array[C::range]
        chars.uniq.each { ranges << (it..it) } # rubocop:disable Style/MapIntoArray
        first_bytes(CodeRanges.normalize(ranges))
      end

      # An invalid byte sequence is read as the code 0.
      #
      #: (Array[C::range] ranges) -> byte_set
      def first_bytes(ranges)
        utf_8 = C.encoding_t(@enc)[:scheme] == C::SCHEME_UTF_8 # rubocop:disable Naming/VariableNumber
        return ALL_BYTES unless utf_8 || @units || ascii_compatible?

        bytes = utf_8 ? utf_8_first_bytes(ranges) : ascii_first_bytes(ranges)
        invalid = ranges.any? { it.first.zero? }
        invalid ? bytes | byte_range(0x80, 0xFF) : bytes
      end

      #: () -> bool
      def ascii_compatible? = C.scheme_info(C.encoding_t(@enc)[:scheme])[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE)

      #: (Array[C::range] ranges) -> byte_set
      def utf_8_first_bytes(ranges)
        bits = 0 #: byte_set
        low = 0 #: u32
        high = 0 #: u32
        found = false
        ranges.each do |range|
          next if range.first > MAX_UTF_8_CODE

          first = lead_byte(range.first)
          last = lead_byte([range.last, MAX_UTF_8_CODE].min)
          if found && first >= low && first <= high + 1
            high = [high, last].max
          else
            bits |= lead_run(low, high) if found
            low = first
            high = last
            found = true
          end
        end
        bits |= lead_run(low, high) if found
        bits
      end

      #: (u32 code) -> u32
      def lead_byte(code)
        return code if code <= 0x7F
        return 0xC0 | (code >> 6) if code <= 0x7FF
        return 0xE0 | (code >> 12) if code <= 0xFFFF

        0xF0 | (code >> 18)
      end

      # No character begins with a byte between ASCII and the lead bytes.
      #
      #: (u32 low, u32 high) -> byte_set
      def lead_run(low, high)
        return byte_range(low, high) if high <= 0x7F || low >= MIN_LEAD_BYTE

        byte_range(low, 0x7F) | byte_range(MIN_LEAD_BYTE, high)
      end

      # Any character out of ASCII begins with a byte out of it.
      #
      #: (Array[C::range] ranges) -> byte_set
      def ascii_first_bytes(ranges)
        bits = 0 #: byte_set
        ranges.each { |range| bits |= byte_range(range.first, [range.last, 0x7F].min) if range.first <= 0x7F }
        ranges.any? { it.last > 0x7F } ? bits | byte_range(0x80, 0xFF) : bits
      end

      #: (String str) -> byte_set
      def unit_bits(str)
        size = 2 #: usize
        big = false
        case C.encoding_t(@enc)[:scheme]
        when C::SCHEME_UTF_16BE, C::SCHEME_WTF_16BE then big = true
        when C::SCHEME_UTF_32LE then size = 4
        when C::SCHEME_UTF_32BE
          size = 4
          big = true
        end
        return byte_range(0x80, 0xFF) if str.bytesize < size

        code = 0 #: u32
        size.times { |i| code = (code * 256) + str.getbyte(big ? i : size - 1 - i) }
        code < 0x80 ? 1 << code : byte_range(0x80, 0xFF)
      end

      #: (u32 first, u32 last) -> byte_set
      def byte_range(first, last) = (ALL_BYTES >> (255 - last)) ^ (ALL_BYTES >> (256 - first))
    end
  end
end
