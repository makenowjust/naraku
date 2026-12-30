# frozen_string_literal: true

module Naraku
  class Compiler
    # The bytes, and the end of the string, from which the matching from each
    # block may succeed: from a byte out of the set, it fails. In an atomic
    # group or a lookaround, reaching its end is a success. The sets of the
    # blocks read backward are not those of their positions. By the units, in
    # a scheme of 16 or 32-bit units, a set has the bit of the code of each
    # unit below 0xFF, and the bit 0xFF for any other unit; the set of a block
    # that does not begin at the boundary of a unit means nothing.
    # @nodoc
    class FirstBytes
      # @rbs!
      #   # @kikyo bits: 257
      #   type byte_set = Integer
      #
      #   # @kikyo fields: block op
      #   type op_place = [usize, usize]
      #
      #   # @kikyo fields: block op code read
      #   type unit_place = [usize, usize, u32, usize]

      ALL_BYTES = (1 << 256) - 1 #: byte_set
      END_OF_STRING = 1 << 256 #: byte_set
      ANYTHING = ALL_BYTES | END_OF_STRING #: byte_set

      # @rbs @ir: IR
      # @rbs @sets: Hash[usize, byte_set]
      # @rbs @fold_strs: Hash[IR::folded_str, byte_set]
      # @rbs @peeks: Hash[usize, byte_set]
      # @rbs @short_strs: Hash[op_place, byte_set]
      # @rbs @bits: FirstByteSets
      # @rbs @entries: Array[byte_set]
      # @rbs @after_looks: Array[byte_set]
      # @rbs @units: bool
      # @rbs @reader_starts: Array[usize]
      # @rbs @readers: Array[usize]
      # @rbs @pending: Array[usize]
      # @rbs @queued: Array[bool]

      #: (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, bool units) -> void
      def initialize(ir, enc, encoding_cache, units)
        @ir = ir
        @units = units
        @sets = {}
        @fold_strs = {}
        @peeks = {}
        @short_strs = {}
        @bits = FirstByteSets.new(enc, CaseFolds.new(enc, encoding_cache), units)
        @entries = Array.new(ir.blocks.size, 0)
        @after_looks = Array.new(ir.num_looks, 0)
        @reader_starts = []
        @readers = []
        @pending = []
        @queued = []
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
          value = before_op(block, i, value)
        end
        values
      end

      #: (usize str) -> byte_set
      def peek_bits(str)
        @peeks[str] ||= FirstByteSets.table_bits(@ir.strs[str])
      end

      # A split can omit its table if neither branch can be ruled out.
      #
      #: (byte_set a, byte_set b) -> bool
      def self.peek_needed?(a, b) = (a & b) != ANYTHING

      # Loop instructions always take a table, even when both ways are open.
      #
      #: () -> String
      def self.all_ways_table = Runtime.peek_table(ANYTHING, ANYTHING)

      #: (C::Encoding enc) -> bool
      def self.ascii_compatible?(enc)
        C.scheme_info(C.encoding_t(enc)[:scheme])[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE)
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
        find_readers
        n = @ir.blocks.size
        @pending = Array.new(n) { it }
        @queued = Array.new(n, true)
        until @pending.empty?
          i = @pending.pop
          @queued[i] = false
          value = transfer(i)
          next if value == @entries[i]

          @entries[i] = value
          enqueue_readers(i)
        end
        @reader_starts.clear
        @readers.clear
        @queued.clear
      end

      # The blocks whose transfers read the entry of the block `k`, or, for `k`
      # past the blocks, the set after the lookaround `k - blocks`, are those
      # of the ranges of the starts.
      #
      #: () -> void
      def find_readers
        n = @ir.blocks.size
        starts = Array.new(n + @ir.num_looks + 1, 0) #: Array[usize]
        @ir.blocks.each do |b|
          @ir.successors(b.term).each { starts[it + 1] += 1 }
          b.ops.each do |op|
            case op
            when IR::LookBegin then starts[n + op.look + 1] += 1
            end
          end
        end
        (starts.size - 1).times { starts[it + 1] += starts[it] }
        readers = Array.new(starts.last, 0) #: Array[usize]
        filled = starts[0, starts.size - 1]
        @ir.blocks.each_with_index do |b, i|
          @ir.successors(b.term).each do |s|
            readers[filled[s]] = i
            filled[s] += 1
          end
          b.ops.each do |op|
            case op
            when IR::LookBegin
              readers[filled[n + op.look]] = i
              filled[n + op.look] += 1
            end
          end
        end
        @reader_starts = starts
        @readers = readers
      end

      #: (usize k) -> void
      def enqueue_readers(k)
        first = @reader_starts[k]
        (@reader_starts[k + 1] - first).times do |e|
          reader = @readers[first + e]
          next if @queued[reader]

          @queued[reader] = true
          @pending << reader
        end
      end

      #: (usize block) -> byte_set
      def transfer(block)
        ops = @ir.blocks[block].ops
        value = after_term(@ir.blocks[block].term)
        ops.size.times { |k| value = before_op(block, ops.size - 1 - k, value) }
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

      #: (usize block, usize index, byte_set value) -> byte_set
      def before_op(block, index, value)
        op = @ir.blocks[block].ops[index]
        case op
        when IR::Str then str_bits(block, index, @ir.strs[op.str])
        when IR::CharSet then @sets[op.set] ||= @bits.set(@ir.ranges_for_set(op.set))
        when IR::StrFold then @fold_strs[[op.fold_str, op.fold]] ||= fold_first_bytes(op.fold_str, op.fold)
        when IR::Any, IR::GraphemeCluster then ALL_BYTES
        when IR::AnyButNewline then @bits.any_but_newline
        when IR::StrBack, IR::CharSetBack, IR::AnyBack, IR::AnyButNewlineBack, IR::GraphemeClusterBack,
             IR::StrFoldBack, IR::AtomicEnd
          ANYTHING
        when IR::LookEnd then end_look(op.look, value)
        when IR::Peek then @units ? value : value & peek_bits(op.table)
        when IR::LookBegin then @ir.looks[op.look][2] ? @after_looks[op.look] : value & @after_looks[op.look]
        else IR.back_ref_groups(op).nil? ? value : ANYTHING
        end
      end

      #: (usize block, usize index, String str) -> byte_set
      def str_bits(block, index, str)
        return @bits.str(str) if str.bytesize >= @bits.unit_size

        @short_strs[[block, index]] ||= units_after(block, index + 1, @bits.read_unit(0, 0, str), str.bytesize)
      end

      #: (usize block, usize index, u32 code, usize read) -> byte_set
      def units_after(block, index, code, read)
        bits = 0 #: byte_set
        stack = [] #: Array[unit_place]
        stack << [block, index, code, read]
        seen = Set.new #: Set[unit_place]
        until stack.empty?
          place = stack.pop
          before = seen.size
          seen << place
          next if seen.size == before

          at, i, unit, count = place
          ops = @ir.blocks[at].ops
          if i < ops.size
            op = ops[i]
            case op
            when IR::Str
              str = @ir.strs[op.str]
              longer = @bits.read_unit(unit, count, str)
              if count + str.bytesize >= @bits.unit_size
                bits |= @bits.unit_bits(longer)
              else
                stack << [at, i + 1, longer, count + str.bytesize]
              end
            else return ALL_BYTES
            end
          else
            term = @ir.blocks[at].term
            case term
            when IR::Goto then stack << [term.block, 0, unit, count]
            when IR::Split then term.blocks.each { stack << [it, 0, unit, count] }
            else return ALL_BYTES
            end
          end
        end
        bits
      end

      #: (usize look, byte_set value) -> byte_set
      def end_look(look, value)
        after = @after_looks[look] | value
        if after != @after_looks[look]
          @after_looks[look] = after
          enqueue_readers(@ir.blocks.size + look)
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
