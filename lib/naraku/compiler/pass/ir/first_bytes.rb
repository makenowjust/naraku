# frozen_string_literal: true

module Naraku
  class Compiler
    # The bytes from which the matching from each block may succeed, and
    # whether it may at the end of the string: a backward analysis of the flow
    # of the blocks, to the least fixed point. The sets may be larger than the
    # true ones, but from a byte out of the set of a block, the matching from
    # it fails.
    #
    # The matching from a block in an atomic group or a lookaround succeeds
    # where it reaches its end, as the atomic group takes the first way its
    # contents reach the end whatever the matching after it does.
    #
    # The sets are not those of the position in the contents of a lookbehind,
    # nor in a subroutine read backward, where the matching moves backward.
    class FirstBytes # :nodoc:
      # @rbs!
      #   # The bit 256 is the end of the string.
      #   %a{bits: 257}
      #   type byte_set = Integer
      #
      #   %a{fields: fold_str fold}
      #   type folded_str = [usize, usize]

      ALL_BYTES = (1 << 256) - 1 #: byte_set
      END_OF_STRING = 1 << 256 #: byte_set
      ANYTHING = ALL_BYTES | END_OF_STRING #: byte_set

      NEWLINE = 0x0A #: u32

      # @rbs @ir: IR
      # @rbs @enc: C::Encoding
      # @rbs @sets: Hash[usize, byte_set]
      # @rbs @fold_strs: Hash[folded_str, byte_set]
      # @rbs @peeks: Hash[usize, byte_set]
      # @rbs @case_folds: CaseFolds
      # @rbs @entries: Array[byte_set]
      # @rbs @after_looks: Array[byte_set]
      # @rbs @changed: bool

      #: (IR ir, C::Encoding enc, C::EncodingCache encoding_cache) -> void
      def initialize(ir, enc, encoding_cache)
        @ir = ir
        @enc = enc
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

      # The blocks in turn from the last, as most go to the blocks after them.
      #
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
        when IR::Str then 1 << @ir.strs[op.str].getbyte(0)
        when IR::CharSet then @sets[op.set] ||= first_bytes(@ir.sets[op.set])
        when IR::StrFold then @fold_strs[[op.fold_str, op.fold]] ||= fold_first_bytes(op.fold_str, op.fold)
        when IR::Any, IR::GraphemeCluster then ALL_BYTES
        when IR::AnyButNewline then ascii_compatible? ? ALL_BYTES ^ (1 << NEWLINE) : ALL_BYTES
        when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack, IR::BackRefLevel, IR::BackRefLevelBack,
             IR::BackRefLevelFold, IR::BackRefLevelFoldBack, IR::StrBack, IR::CharSetBack, IR::AnyBack,
             IR::AnyButNewlineBack, IR::GraphemeClusterBack, IR::StrFoldBack, IR::AtomicEnd
          ANYTHING
        when IR::LookEnd then end_look(op.look, value)
        when IR::Peek then value & peek_bits(op.table)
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

      # The bytes (and the end) whose entries of a table of PEEK have the bit
      # 0.
      #
      #: (String table) -> byte_set
      def table_bits(table)
        bits = 0 #: byte_set
        table.bytesize.times { |i| bits |= 1 << i if table.getbyte(i).odd? }
        bits
      end

      # The first bytes of the characters whose case foldings are a prefix of
      # the string after the case folding `fold_str`.
      #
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

      # An invalid byte sequence is read as the code 0. Nothing is known of the
      # bytes of the encodings incompatible with ASCII.
      #
      #: (Array[C::range] ranges) -> byte_set
      def first_bytes(ranges)
        utf_8 = C.encoding_t(@enc)[:scheme] == C::SCHEME_UTF_8 # rubocop:disable Naming/VariableNumber
        return ALL_BYTES unless utf_8 || ascii_compatible?

        bytes = utf_8 ? utf_8_first_bytes(ranges) : ascii_first_bytes(ranges)
        invalid = ranges.any? { it.first.zero? }
        invalid ? bytes | byte_range(0x80, 0xFF) : bytes
      end

      #: () -> bool
      def ascii_compatible? = C.scheme_info(C.encoding_t(@enc)[:scheme])[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE)

      #: (Array[C::range] ranges) -> byte_set
      def utf_8_first_bytes(ranges)
        bits = 0 #: byte_set
        ranges.each do |range|
          bits |= lead_bytes(range.first, range.last, 0, 0x7F, 0, 0)
          bits |= lead_bytes(range.first, range.last, 0x80, 0x7FF, 0xC0, 6)
          bits |= lead_bytes(range.first, range.last, 0x800, 0xFFFF, 0xE0, 12)
          bits |= lead_bytes(range.first, range.last, 0x10000, 0x10FFFF, 0xF0, 18)
        end
        bits
      end

      # The first bytes in UTF-8 of the codes from `first` to `last` whose
      # sequences are of the length of those from `lo` to `hi`.
      #
      #: (u32 first, u32 last, u32 lo, u32 hi, u32 lead, u32 shift) -> byte_set
      def lead_bytes(first, last, lo, hi, lead, shift)
        a = [first, lo].max
        b = [last, hi].min
        a > b ? 0 : byte_range(lead | (a >> shift), lead | (b >> shift))
      end

      # In an encoding compatible with ASCII, a byte of ASCII is its
      # character; any other character begins with a byte out of it.
      #
      #: (Array[C::range] ranges) -> byte_set
      def ascii_first_bytes(ranges)
        bits = 0 #: byte_set
        ranges.each { |range| bits |= byte_range(range.first, [range.last, 0x7F].min) if range.first <= 0x7F }
        ranges.any? { it.last > 0x7F } ? bits | byte_range(0x80, 0xFF) : bits
      end

      #: (u32 first, u32 last) -> byte_set
      def byte_range(first, last) = (ALL_BYTES >> (255 - last)) ^ (ALL_BYTES >> (256 - first))
    end
  end
end
