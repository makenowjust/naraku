# frozen_string_literal: true

module Naraku
  class Compiler
    # The prefilter of a program: conditions at the positions from which the
    # matching may succeed, checked before it tries a position.
    # The guesses of how rare the bytes are are numbers of a fixed point,
    # compared exactly, so that the Ruby and the C choose the same prefilter.
    # @nodoc
    module Prefilter
      # @rbs!
      #   # Without the bit of the end.
      #   type byte_set = FirstBytes::byte_set
      #
      #   # `all` is whether the sets are all that an operation reads.
      #   # @kikyo fields: sets all
      #   type known = [Array[byte_set], bool]
      #
      #   # The offsets of the rarest byte of a literal and of the rarest other
      #   # one, or of the same byte in a literal of one.
      #   # @kikyo fields: first second
      #   type pair = [u32, u32]

      #: (IR ir, C::Encoding enc, FirstBytes first_bytes, FirstBytes? first_units) -> Runtime::prefilter_t
      def self.of(ir, enc, first_bytes, first_units) = Reader.new(ir, enc, first_bytes, first_units).fields

      # The prefilter that `Reader` makes of a program of the string `str`
      # alone, whose `len` bytes are at `offset` of `bytes`; nil if a row of
      # `Rows` would hold only some of them.
      #
      # @kikyo no_arena
      #: (String bytes, usize offset, usize len, u32 str, C::Encoding enc) -> Runtime::prefilter_t?
      def self.of_string(bytes, offset, len, str, enc)
        return nil if len.zero? || len > Rows::MAX_ROW_LEN

        first, second = rarest_pair(bytes, offset, len, enc)
        {
          kind: Runtime::PREFILTER_LITERAL, str:, offset: first, offset2: second, min_distance: 0, max_distance: 0,
          flags: 0, head: 0, min_len: len, max_to_end: Runtime::PREFILTER_NO_BOUND, max_reach: len
        }
      end

      # Of the literal of `len` bytes at `offset` of `bytes`.
      #
      # @kikyo no_arena
      #: (String bytes, usize offset, usize len, C::Encoding enc) -> pair
      def self.rarest_pair(bytes, offset, len, enc)
        first = 0 #: usize
        first_rank = rank(bytes.getbyte(offset), enc)
        i = 1 #: usize
        while i < len
          byte_rank = rank(bytes.getbyte(offset + i), enc)
          if byte_rank < first_rank
            first = i
            first_rank = byte_rank
          end
          i += 1
        end
        second = first
        second_rank = 0 #: u8
        i = 0
        while i < len
          byte_rank = rank(bytes.getbyte(offset + i), enc)
          if i != first && (second == first || byte_rank < second_rank)
            second = i
            second_rank = byte_rank
          end
          i += 1
        end
        [first, second]
      end

      # The space and the letters of English text by their frequency.
      COMMON = ' etaoinshrdlcumwfgypbvkjxqz' #: String

      # In UTF-8, a byte that begins a character is as common as a lowercase
      # letter, and the bytes after it are spread over 64.
      #
      # @kikyo no_arena
      #: (u8 byte, C::Encoding enc) -> u8
      def self.rank(byte, enc)
        COMMON.bytesize.times { |i| return 255 - i if COMMON.getbyte(i) == byte }

        utf8 = C.encoding_t(enc)[:scheme] == C::SCHEME_UTF_8
        return utf8 ? 190 : 150 if byte >= 0xC0
        return utf8 ? 130 : 150 if byte >= 0x80
        return 200 if byte.between?(0x61, 0x7A)
        return 100 if byte.between?(0x41, 0x5A) || byte.between?(0x30, 0x39) || byte == 0x0A || byte == 0x2C || byte == 0x2E
        return 50 if byte.between?(0x21, 0x7E)

        0
      end

      #: (FirstBytes::byte_set first) -> String?
      def self.head_bits(first)
        return nil if first.allbits?(FirstBytes::ALL_BYTES)

        table = Array.new(Runtime::PEEK_SIZE, 0) #: Array[u8]
        bytes_of(first & FirstBytes::ALL_BYTES).each { table[it] = 1 }
        table[Runtime::PEEK_SIZE - 1] = 1 if first.anybits?(FirstBytes::END_OF_STRING)
        table.pack('C*')
      end

      #: () -> Runtime::prefilter_t
      def self.none
        {
          kind: Runtime::PREFILTER_NONE, str: 0, offset: 0, offset2: 0, min_distance: 0, max_distance: 0, flags: 0,
          head: 0, min_len: 0, max_to_end: Runtime::PREFILTER_NO_BOUND, max_reach: Runtime::PREFILTER_NO_BOUND
        }
      end

      #: (IR::op op) -> bool
      def self.zero_width?(op)
        case op
        when IR::Assert, IR::Peek, IR::WordBoundary, IR::NotWordBoundary, IR::GraphemeBoundary, IR::NotGraphemeBoundary,
             IR::CaptureBegin, IR::CaptureEnd, IR::Keep, IR::RepeatInit, IR::AtomicBegin, IR::AtomicEnd
          true
        else false
        end
      end

      #: (Array[IR::op] ops, usize i, usize stop) -> u32?
      def self.look_end_index(ops, i, stop)
        first = ops[i]
        return nil unless first.is_a?(IR::LookBegin)

        j = i + 1
        while j < stop
          op = ops[j]
          return j if op.is_a?(IR::LookEnd) && op.look == first.look

          j += 1
        end
        nil
      end

      # Returns ops.size at the end of the block, or nil if a lookaround spans blocks.
      #
      #: (Array[IR::op] ops, usize i) -> usize?
      def self.next_read(ops, i)
        while i < ops.size
          op = ops[i]
          if op.is_a?(IR::LookBegin)
            j = look_end_index(ops, i, ops.size)
            return nil if j.nil?

            i = j + 1
          elsif zero_width?(op)
            i += 1
          else
            break
          end
        end
        i
      end

      #: (IR ir, IR::term? term) -> u32?
      def self.next_block(ir, term)
        case term
        when IR::Goto then term.block
        when IR::Repeat then ir.repeats[term.repeat][0].positive? ? term.body : nil
        when IR::NegLook then term.after
        end
      end

      # A set of more bytes is read in the order of the bytes.
      MAX_SPARSE_BYTES = 8 #: usize

      # The bytes of a set, from the least.
      #
      #: (byte_set set) -> Array[u8]
      def self.bytes_of(set)
        bytes = Array.new(set.to_s(2).count('1'), 0) #: Array[u8]
        if bytes.size > MAX_SPARSE_BYTES
          byte = 0 #: usize
          bytes.size.times do |i|
            byte += 1 until set.anybits?(1 << byte)
            bytes[i] = byte
            byte += 1
          end
          return bytes
        end

        rest = set
        i = bytes.size
        until rest.zero?
          i -= 1
          bytes[i] = rest.bit_length - 1
          rest ^= 1 << bytes[i]
        end
        bytes
      end

      class ByteSets
        # @rbs @ir: IR
        # @rbs @enc: C::Encoding
        # @rbs @lengths: Lengths

        #: (IR ir, C::Encoding enc, Lengths lengths) -> void
        def initialize(ir, enc, lengths)
          @ir = ir
          @enc = enc
          @lengths = lengths
        end

        #: (IR::op op, usize max) -> known
        def of(op, max)
          sets = [] #: Array[byte_set]
          all = append(sets, op, max)
          [sets, all]
        end

        #: (Array[byte_set] sets, IR::op op, usize max) -> bool
        def append(sets, op, max)
          case op
          when IR::Str
            bytes = @ir.strs[op.str]
            append_bytes(sets, bytes, max)
            bytes.bytesize <= max
          when IR::CharSet
            first = sets.size
            append_set(sets, op.set)
            return sets.size != first if sets.size - first <= max

            sets.pop while sets.size - first > max
            false
          when IR::StrFold then append_fold(sets, op.fold_str, op.fold, max)
          else false
          end
        end

        # A set with the code 0 gives nothing, as an invalid byte sequence is
        # read as it.
        #
        #: (usize set) -> Array[byte_set]
        def of_set(set)
          sets = [] #: Array[byte_set]
          append_set(sets, set)
          sets
        end

        #: (Array[byte_set] sets, usize set) -> void
        def append_set(sets, set)
          ranges = @ir.ranges_for_set(set)
          return if ranges.empty? || ranges[0].first.zero?

          if ranges.size == 1 && ranges[0].first == ranges[0].last
            char = @lengths.encode(ranges[0].first)
            append_bytes(sets, char, char.bytesize)
            return
          end
          return unless FirstBytes.ascii_compatible?(@enc) && ranges.last.last <= 0x7F

          bytes = 0 #: byte_set
          ranges.each do |range|
            code = range.first
            while code <= range.last
              bytes |= 1 << code
              code += 1
            end
          end
          sets << bytes
        end

        #: (usize fold_str, usize fold, usize i) -> Array[Lengths::fold_option]
        def fold_options(fold_str, fold, i)
          return [] if @ir.fold_strs[fold_str][i].zero?

          @lengths.fold_options(fold_str, fold, i)
        end

        private

        #: (Array[byte_set] sets, String bytes, usize max) -> void
        def append_bytes(sets, bytes, max)
          [bytes.bytesize, max].min.times { sets << (1 << bytes.getbyte(it)) }
        end

        #: (Array[byte_set] sets, usize fold_str, usize fold, usize max) -> bool
        def append_fold(sets, fold_str, fold, max) # rubocop:disable Naming/PredicateMethod
          first = sets.size
          @ir.fold_strs[fold_str].size.times do |i|
            encoded = fold_variants(fold_str, fold, i)
            return false if encoded.empty?

            encoded[0].bytesize.times do |j|
              return false if sets.size - first == max

              set = 0 #: byte_set
              encoded.each { set |= 1 << it.getbyte(j) }
              sets << set
            end
          end
          true
        end

        #: (usize fold_str, usize fold, usize i) -> Array[String]
        def fold_variants(fold_str, fold, i)
          options = fold_options(fold_str, fold, i)
          return [] if options.empty? || options.any? { |n, bytes| n > 1 || bytes.empty? }

          encoded = options.map { it[1] }
          encoded.all? { it.bytesize == encoded[0].bytesize } ? encoded : []
        end
      end

      class Rows
        # `min` and `max` are the bytes from the position to the row.
        Row = Data.define(
          :sets, #: Array[byte_set]
          :min, #: usize
          :max #: usize?
        )

        Frame = Data.define(
          :resume, #: usize
          :stop, #: usize
          :pos, #: Lengths::length
          :row, #: Array[byte_set]
          :row_pos #: Lengths::length
        )

        # A row ends there, and so does its scan, so that the rows from the
        # blocks of a chain do not take time in the square of their number.
        MAX_ROW_LEN = 128 #: usize

        # @rbs @ir: IR
        # @rbs @lengths: Lengths
        # @rbs @byte_sets: ByteSets
        # @rbs @rows: Array[Row]
        # @rbs @row: Array[byte_set]
        # @rbs @row_pos: Lengths::length
        # @rbs @full: bool
        # @rbs @required: Array[bool]
        # @rbs @spare: Array[Array[byte_set]]
        # @rbs @frames: Array[Frame]
        # @rbs @scanned: Array[usize]
        # @rbs @scans: usize

        #: (IR ir, Lengths lengths, ByteSets byte_sets) -> void
        def initialize(ir, lengths, byte_sets)
          @ir = ir
          @lengths = lengths
          @byte_sets = byte_sets
          @required = Array.new(ir.blocks.size, false)
          lengths.required_blocks.each { @required[it] = true }
          @rows = []
          @row = []
          @row_pos = [0, 0]
          @full = false
          # Reused so that the scans of all the blocks take the space of one.
          @spare = []
          @frames = []
          @scanned = Array.new(ir.blocks.size, 0)
          @scans = 0
        end

        # The rows are valid until the next call, which reuses their arrays.
        #
        #: (usize block) -> Array[Row]
        def of(block)
          recycle_rows
          @full = false
          depth = @lengths.depth(block)
          min, max = @lengths.distance(block)
          return @rows if depth.nil? || !depth.zero? || min.nil?

          pos = [min, max] #: Lengths::length?
          @scans += 1
          current = block #: u32?
          while current && @scanned[current] != @scans && pos
            break if current != block && @row.empty? && own_rows?(current, pos)

            @scanned[current] = @scans
            pos = scan(@ir.blocks[current].ops, pos)
            current = Prefilter.next_block(@ir, @ir.blocks[current].term)
          end
          flush
          @rows
        end

        private

        #: () -> void
        def recycle_rows
          until @rows.empty?
            sets = @rows.last.sets
            sets.pop until sets.empty?
            @spare << sets
            @rows.pop
          end
        end

        #: () -> Array[byte_set]
        def new_row
          return [] if @spare.empty?

          @spare.pop
        end

        # Its own rows are read too, so a scan from a block before it ends
        # there.
        #
        #: (usize block, Lengths::length pos) -> bool
        def own_rows?(block, pos)
          depth = @lengths.depth(block)
          return false if !@required[block] || depth.nil? || !depth.zero?

          min, max = @lengths.distance(block)
          pos_min, pos_max = pos
          return false if min.nil? || min != pos_min
          return max.nil? if pos_max.nil?

          !max.nil? && max == pos_max
        end

        #: (Array[IR::op] ops, Lengths::length pos) -> Lengths::length?
        def scan(ops, pos)
          frames = @frames
          i = 0 #: usize
          stop = ops.size
          while i < stop || !frames.empty?
            if i == stop
              flush
              frame = frames.pop
              i = frame.resume
              stop = frame.stop
              pos = frame.pos
              resume_row(frame)
              next
            end
            op = ops[i]
            if op.is_a?(IR::LookBegin)
              j = Prefilter.look_end_index(ops, i, stop)
              if j.nil?
                return nil if frames.empty?

                i = stop
              elsif @ir.looks[op.look][2]
                i = j + 1
              else
                frames << Frame.new(j + 1, stop, pos, @row, @row_pos)
                @row = new_row
                stop = j
                i += 1
              end
            else
              pos = scan_op(op, pos) unless Prefilter.zero_width?(op)
              i += 1
              if @full
                until frames.empty?
                  resume_row(frames.pop)
                  flush
                end
                return nil
              end
            end
          end
          pos
        end

        #: (Frame frame) -> void
        def resume_row(frame)
          @spare << @row
          @row = frame.row
          @row_pos = frame.row_pos
        end

        #: (IR::op op, Lengths::length pos) -> Lengths::length
        def scan_op(op, pos)
          room = MAX_ROW_LEN - @row.size
          first = @row.size
          all = @byte_sets.append(@row, op, room + 1)
          added = @row.size - first
          @row_pos = pos if first.zero? && added.positive?
          if added > room
            @row.pop
            flush
            @full = true
            return pos
          end
          return add(pos, [added, added]) if all

          flush
          add(pos, @lengths.op_length(op))
        end

        #: (Lengths::length pos, Lengths::length len) -> Lengths::length
        def add(pos, len)
          min, max = pos
          len_min, len_max = len
          [min + len_min, max.nil? || len_max.nil? ? nil : max + len_max]
        end

        #: () -> void
        def flush
          return if @row.empty?

          min, max = @row_pos
          @rows << Row.new(@row, min, max)
          @row = new_row
        end
      end

      class Literals
        # @rbs!
        #   # @kikyo fields: block index prefix
        #   type literal_place = [usize, usize, Array[u8]]

        MAX_LITERAL_LEN = 16 #: usize

        MAX_LITERAL_STATES = 4096 #: usize

        # A set of more bytes is passed over before a literal.
        MAX_SPELLED_BYTES = 10 #: usize

        # @rbs @ir: IR
        # @rbs @byte_sets: ByteSets
        # @rbs @lengths: Lengths?
        # @rbs @stack: Array[literal_place]
        # @rbs @literals: Array[Array[u8]]
        # @rbs @spelled: Array[Array[u8]]
        # @rbs @max: usize
        # @rbs @far: bool
        # @rbs @noted: bool

        # With `lengths`, the operations of many bytes before a literal are
        # passed over, and `min` and `max` are the distances of the literals.
        #
        #: (IR ir, ByteSets byte_sets, Lengths? lengths) -> void
        def initialize(ir, byte_sets, lengths)
          @ir = ir
          @byte_sets = byte_sets
          @lengths = lengths
          @stack = [[0, 0, []]]
          @literals = []
          @spelled = []
          @min = 0
          @max = 0
          @far = false
          @noted = false
        end

        attr_reader :min #: usize

        #: () -> usize?
        def max = @far ? nil : @max

        # The literals that every match begins with; nil if a path may read no
        # known byte first. Only the beginnings of the blocks where the paths
        # join are reached again, so only those places are remembered.
        #
        #: () -> Array[Array[u8]]?
        def find
          joined = joins
          seen = Set.new #: Set[literal_place]
          count = 0 #: usize
          until @stack.empty?
            place = @stack.pop
            block, i, prefix = place
            if i.zero? && joined[block]
              before = seen.size
              seen << place
              next if seen.size == before
            end
            return nil if count == MAX_LITERAL_STATES

            count += 1
            paths(block, i, prefix, Runtime::TEDDY_MAX_LITERALS - @literals.size - @stack.size)
            return nil if !@literals.empty? && @literals.last.empty?
          end
          # In the sorted literals, those that begin with one follow it. They
          # come mostly in the descending order.
          reversed = [] #: Array[Array[u8]]
          @literals.size.times { reversed << @literals[@literals.size - 1 - it] }
          kept = [] #: Array[Array[u8]]
          reversed.sort.each do |literal|
            kept << literal if kept.empty? || !begins_with?(literal, kept.last)
          end
          kept
        end

        private

        #: () -> Array[bool]
        def joins
          entered = Array.new(@ir.blocks.size, false) #: Array[bool]
          joins = Array.new(@ir.blocks.size, false) #: Array[bool]
          entered[0] = true
          @ir.blocks.each do |b|
            term = b.term
            case term
            when IR::Goto then enter(entered, joins, term.block)
            when IR::Split then term.blocks.each { enter(entered, joins, it) }
            when IR::Repeat then enter(entered, joins, term.body)
            when IR::NegLook then enter(entered, joins, term.after)
            end
          end
          joins
        end

        #: (Array[bool] entered, Array[bool] joins, usize block) -> void
        def enter(entered, joins, block)
          joins[block] = true if entered[block]
          entered[block] = true
        end

        #: (Array[u8] literal, Array[u8] prefix) -> bool
        def begins_with?(literal, prefix)
          return false if prefix.size > literal.size

          prefix.each_with_index { |byte, i| return false unless literal[i] == byte }
          true
        end

        #: (usize block, usize i, Array[u8] prefix, usize budget) -> void
        def paths(block, i, prefix, budget)
          ops = @ir.blocks[block].ops
          lengths = @lengths
          distance = [0, 0] #: Lengths::length
          if lengths && prefix.empty?
            min, max = lengths.distance(block)
            depth = lengths.depth(block)
            if min.nil? || depth.nil? || !depth.zero?
              @literals << prefix
              return
            end
            distance = [min, max]
          end
          while i < ops.size
            j = Prefilter.next_read(ops, i)
            if j.nil?
              @literals << prefix
              return
            end
            break if j == ops.size

            op = ops[j]
            i = j + 1
            if lengths && prefix.empty? && wide?(op)
              distance = add_length(distance, op, lengths)
              next
            end

            note_distance(distance) if lengths && prefix.empty?
            sets, all = @byte_sets.of(op, MAX_LITERAL_LEN + 1 - prefix.size)
            complete = spell(prefix, sets, budget)
            unless complete && all
              @spelled.each { @literals << it }
              return
            end
            if @spelled.size > 1
              @spelled.each { @stack << [block, i, it] }
              return
            end

            prefix = @spelled[0]
          end
          paths_after(@ir.blocks[block].term, prefix, budget)
        end

        #: (IR::op op) -> bool
        def wide?(op)
          sets, = @byte_sets.of(op, 1)
          sets.empty? || sets[0].to_s(2).count('1') > MAX_SPELLED_BYTES
        end

        #: (Lengths::length distance, IR::op op, Lengths lengths) -> Lengths::length
        def add_length(distance, op, lengths)
          min, max = distance
          len_min, len_max = lengths.op_length(op)
          [min + len_min, max.nil? || len_max.nil? ? nil : max + len_max]
        end

        #: (Lengths::length distance) -> void
        def note_distance(distance)
          min, max = distance
          @min = min if !@noted || min < @min
          @far = true if max.nil?
          @max = max if !max.nil? && (!@noted || max > @max)
          @noted = true
        end

        #: (IR::term? term, Array[u8] prefix, usize budget) -> void
        def paths_after(term, prefix, budget)
          case term
          when IR::Goto then @stack << [term.block, 0, prefix]
          when IR::Split
            if term.blocks.size > budget
              @literals << prefix
            else
              term.blocks.each { @stack << [it, 0, prefix] }
            end
          when IR::Repeat
            if @ir.repeats[term.repeat][0].positive?
              @stack << [term.body, 0, prefix]
            else
              @literals << prefix
            end
          when IR::NegLook then @stack << [term.after, 0, prefix]
          else @literals << prefix unless term.is_a?(IR::Fail)
          end
        end

        # False if not all the sets are spelled within the limits.
        #
        #: (Array[u8] prefix, Array[byte_set] sets, usize budget) -> bool
        def spell(prefix, sets, budget)
          @spelled.clear
          choices = [] #: Array[Array[u8]]
          count = 1 #: usize
          complete = true
          k = 0 #: usize
          while k < sets.size
            size = sets[k].to_s(2).count('1') #: usize
            if prefix.size + choices.size == MAX_LITERAL_LEN || count * size > budget
              complete = false
              k = sets.size
            else
              count *= size
              choices << Prefilter.bytes_of(sets[k])
              k += 1
            end
          end
          if choices.empty?
            @spelled << prefix
            return complete
          end

          digits = Array.new(choices.size, 0) #: Array[usize]
          after = Array.new(choices.size, 0) #: Array[u8]
          count.times do
            choices.each_with_index { |bytes, d| after[d] = bytes[digits[d]] }
            @spelled << (prefix + after)
            d = choices.size
            while d.positive?
              d -= 1
              digits[d] += 1
              break if digits[d] < choices[d].size

              digits[d] = 0
            end
          end
          complete
        end
      end

      class SetLiterals
        # @rbs!
        #   # `fold_at` is the position in the string of case folding of the
        #   # operation at `index`.
        #   # @kikyo fields: block index fold_at prefix
        #   type set_place = [usize, usize, usize, Array[byte_set]]

        MAX_LEN = 16 #: usize

        # A literal forks where the characters that fold alike differ in length
        # only while it is shorter, as Teddy reads as many sets of each.
        MIN_LEN = 3 #: usize

        # @rbs @ir: IR
        # @rbs @byte_sets: ByteSets
        # @rbs @stack: Array[set_place]
        # @rbs @literals: Array[Array[byte_set]]

        #: (IR ir, ByteSets byte_sets) -> void
        def initialize(ir, byte_sets)
          @ir = ir
          @byte_sets = byte_sets
          @stack = [[0, 0, 0, []]]
          @literals = []
          @folded = false
        end

        attr_reader :folded #: bool

        #: () -> Array[Array[byte_set]]?
        def find
          count = 0 #: usize
          until @stack.empty?
            return nil if count == Literals::MAX_LITERAL_STATES

            count += 1
            block, i, fold_at, prefix = @stack.pop
            paths(block, i, fold_at, prefix)
            return nil if !@literals.empty? && @literals.last.empty?
            return nil if @literals.size + @stack.size > Runtime::TEDDY_MAX_LITERALS
          end
          kept = [] #: Array[Array[byte_set]]
          @literals.each { kept << it unless kept.include?(it) }
          kept
        end

        private

        #: (usize block, usize i, usize fold_at, Array[byte_set] prefix) -> void
        def paths(block, i, fold_at, prefix)
          ops = @ir.blocks[block].ops
          while i < ops.size
            j = Prefilter.next_read(ops, i)
            if j.nil?
              @literals << prefix
              return
            end
            break if j == ops.size

            op = ops[j]
            i = j + 1
            if op.is_a?(IR::StrFold)
              @folded = true
              after = fold_sets(block, j, fold_at, prefix, op.fold_str, op.fold)
              return if after.nil?

              prefix = after
            else
              sets, all = @byte_sets.of(op, MAX_LEN - prefix.size)
              wide = sets.any? { it.to_s(2).count('1') > Literals::MAX_SPELLED_BYTES }
              unless wide
                prefix = prefix.dup
                sets.each { prefix << it }
              end
              if wide || !all || prefix.size == MAX_LEN
                @literals << prefix
                return
              end
            end
            fold_at = 0
          end
          paths_after(@ir.blocks[block].term, prefix)
        end

        # The prefix after the rest of the string of case folding, or nil if
        # the literal ends or forks in it.
        #
        #: (usize block, usize i, usize fold_at, Array[byte_set] prefix, usize fold_str, usize fold) -> Array[byte_set]?
        def fold_sets(block, i, fold_at, prefix, fold_str, fold)
          codes = @ir.fold_strs[fold_str]
          at = fold_at
          result = prefix.dup
          while at < codes.size
            options = @byte_sets.fold_options(fold_str, fold, at)
            if options.empty? || options.any? { it[1].empty? } || result.size == MAX_LEN
              @literals << result
              return nil
            end
            n, bytes = options[0]
            alike = options.all? { it[0] == n && it[1].bytesize == bytes.bytesize }
            unless alike
              if result.size >= MIN_LEN
                @literals << result
                return nil
              end
              fork(block, i, at, result, options)
              return nil
            end
            append_options(result, options, bytes.bytesize)
            at += n
          end
          result
        end

        #: (usize block, usize i, usize at, Array[byte_set] prefix, Array[Lengths::fold_option] options) -> void
        def fork(block, i, at, prefix, options)
          options.each_with_index do |(n, bytes), k|
            first = true
            k.times { |j| first = false if options[j][0] == n && options[j][1].bytesize == bytes.bytesize }
            next unless first

            group = [] #: Array[Lengths::fold_option]
            options.each { group << it if it[0] == n && it[1].bytesize == bytes.bytesize }
            forked = prefix.dup
            append_options(forked, group, bytes.bytesize)
            @stack << [block, i, at + n, forked]
          end
        end

        #: (Array[byte_set] prefix, Array[Lengths::fold_option] options, usize size) -> void
        def append_options(prefix, options, size)
          size.times do |j|
            next if prefix.size == MAX_LEN

            set = 0 #: byte_set
            options.each { set |= 1 << it[1].getbyte(j) }
            prefix << set
          end
        end

        #: (IR::term? term, Array[byte_set] prefix) -> void
        def paths_after(term, prefix)
          case term
          when IR::Goto then @stack << [term.block, 0, 0, prefix]
          when IR::Split then term.blocks.each { @stack << [it, 0, 0, prefix] }
          when IR::Repeat
            if @ir.repeats[term.repeat][0].positive?
              @stack << [term.body, 0, 0, prefix]
            else
              @literals << prefix
            end
          when IR::NegLook then @stack << [term.after, 0, 0, prefix]
          else @literals << prefix unless term.is_a?(IR::Fail)
          end
        end
      end

      class Columns
        # As many as the masks of Teddy.
        MAX_LEN = 3 #: usize

        # @rbs!
        #   # @kikyo fields: block pos
        #   type column_place = [usize, usize]

        # @rbs @ir: IR
        # @rbs @byte_sets: ByteSets
        # @rbs @stack: Array[column_place]
        # @rbs @seen: Array[bool]
        # @rbs @sets: Array[byte_set]
        # @rbs @len: usize

        #: (IR ir, ByteSets byte_sets) -> void
        def initialize(ir, byte_sets)
          @ir = ir
          @byte_sets = byte_sets
          @stack = [[0, 0]]
          @seen = Array.new(ir.blocks.size * MAX_LEN, false)
          @sets = Array.new(MAX_LEN, 0)
          @len = MAX_LEN
        end

        #: () -> Array[byte_set]
        def find
          until @stack.empty?
            block, pos = @stack.pop
            next if pos >= @len || @seen[(block * MAX_LEN) + pos]

            @seen[(block * MAX_LEN) + pos] = true
            walk(block, pos)
          end
          @sets[0, @len]
        end

        private

        #: (usize block, usize pos) -> void
        def walk(block, pos)
          ops = @ir.blocks[block].ops
          i = 0 #: usize
          while i < ops.size
            j = Prefilter.next_read(ops, i)
            if j.nil?
              stop(pos)
              return
            end
            break if j == ops.size

            op = ops[j]
            i = j + 1
            sets, all = @byte_sets.of(op, @len - pos)
            sets.each_with_index { |set, k| @sets[pos + k] |= set }
            pos += sets.size
            unless all
              stop(pos)
              return
            end
            return if pos >= @len
          end
          walk_after(@ir.blocks[block].term, pos)
        end

        #: (IR::term? term, usize pos) -> void
        def walk_after(term, pos)
          case term
          when IR::Goto then @stack << [term.block, pos]
          when IR::Split then term.blocks.each { @stack << [it, pos] }
          when IR::Repeat
            if @ir.repeats[term.repeat][0].positive?
              @stack << [term.body, pos]
            else
              stop(pos)
            end
          when IR::NegLook then @stack << [term.after, pos]
          else stop(pos) unless term.is_a?(IR::Fail)
          end
        end

        #: (usize pos) -> void
        def stop(pos)
          @len = pos if pos < @len
        end
      end

      module Packing
        #: (Array[Array[u8]] literals) -> String
        def self.literals(literals)
          size = 0 #: usize
          literals.each { size += 1 + it.size }
          bytes = Array.new(size, 0) #: Array[u8]
          k = 0 #: usize
          literals.each do |literal|
            bytes[k] = literal.size
            k += 1
            literal.each do |byte|
              bytes[k] = byte
              k += 1
            end
          end
          bytes.pack('C*')
        end

        #: (Array[Array[byte_set]] literals) -> String
        def self.literals_of_sets(literals)
          size = 0 #: usize
          literals.each { size += 1 + (32 * it.size) }
          bytes = Array.new(size, 0) #: Array[u8]
          k = 0 #: usize
          literals.each do |sets|
            bytes[k] = sets.size
            k = write_sets(bytes, k + 1, sets)
          end
          bytes.pack('C*')
        end

        #: (Array[byte_set] sets) -> String
        def self.sets(sets)
          bytes = Array.new(32 * sets.size, 0) #: Array[u8]
          write_sets(bytes, 0, sets)
          bytes.pack('C*')
        end

        #: (Array[u8] bytes, usize offset, Array[byte_set] sets) -> usize
        def self.write_sets(bytes, offset, sets)
          sets.each do |set|
            rest = set
            until rest.zero?
              bit = rest.bit_length - 1
              bytes[offset + (bit / 8)] |= 128 >> (7 - (bit % 8))
              rest ^= 1 << bit
            end
            offset += 32
          end
          offset
        end
      end

      # Not `Prefilter`, whose names in C would be those of the engine.
      class Reader # rubocop:disable Metrics/ClassLength
        # @rbs!
        #   # @kikyo fields: kind str offset offset2 min_distance max_distance
        #   type needle_fields = [Runtime::prefilter_kind_t, u32, u32, u32, u32, u32]
        #
        #   type meeting = :assertion | :reading | :neither
        #
        #   # `line` is whether `^` is before the block.
        #   # @kikyo fields: block line
        #   type entered = [usize, bool]

        Needle = Data.define(
          :kind, #: Runtime::prefilter_kind_t
          :sets, #: Array[byte_set]
          :min, #: usize
          :max #: usize?
        )

        MAX_SETS = 32 #: usize

        FRACTION_BITS = 30 #: usize
        ONE = 1 << FRACTION_BITS #: u64

        # A search finds a needle at no bounded distance only to know that it
        # is still after a position.
        MIN_UNBOUNDED_VALUE = 8 * ONE #: u64

        # A search for sets of many bytes each is slower than one for the
        # first bytes alone.
        MIN_SETS_VALUE = 4 * ONE #: u64

        # A search finds up to these first bytes by `memchr` or SIMD instead of
        # the table.
        MAX_SEARCHED_BYTES = 3 #: usize

        # More first bytes of literals than these leave a search of them with
        # most of the positions, as `INK_PREFILTER_WEAK_BYTES` of the engine.
        WEAK_BYTES = 32 #: usize

        MAX_ANCHOR_RANK = 200 #: u8

        # @rbs @ir: IR
        # @rbs @enc: C::Encoding
        # @rbs @first_bytes: FirstBytes
        # @rbs @first_units: FirstBytes?
        # @rbs @lengths: Lengths
        # @rbs @byte_sets: ByteSets
        # @rbs @rows: Rows
        # @rbs @predecessors: Array[Array[usize]]
        # @rbs @referenced: Set[u32]?
        # @rbs @best: Needle?
        # @rbs @best_value: u64
        # @rbs @inner_literals: Array[Array[u8]]

        #: (IR ir, C::Encoding enc, FirstBytes first_bytes, FirstBytes? first_units) -> void
        def initialize(ir, enc, first_bytes, first_units)
          @ir = ir
          @enc = enc
          @first_bytes = first_bytes
          @first_units = first_units
          @lengths = Lengths.new(ir, enc)
          @byte_sets = ByteSets.new(ir, enc, @lengths)
          @rows = Rows.new(ir, @lengths, @byte_sets)
          @predecessors = []
          @referenced = nil
          @best = nil
          @best_value = 0
          @inner_literals = []
        end

        #: () -> Runtime::prefilter_t
        def fields
          min_len = bound(@lengths.min)
          to_end = max_to_end
          reach = bound(@lengths.reach)
          return fixed_fields(Runtime::PREFILTER_BEGIN_STRING, 0, 0, min_len, to_end, reach) if starts_with?(:begin_string)
          return fixed_fields(Runtime::PREFILTER_END_PREVIOUS_MATCH, 0, 0, min_len, to_end, reach) if starts_with?(:end_previous_match)

          flags = 0 #: Runtime::prefilter_flag_t
          flags |= Runtime::PREFILTER_LINE_HEAD if starts_with?(:begin_line)
          flags |= dot_star
          needle = best_needle
          sets_literals = literals_of_sets(needle)
          if sets_literals
            flags |= Runtime::PREFILTER_SET_LITERALS
            return fixed_fields(Runtime::PREFILTER_LITERALS, @ir.str(Packing.literals_of_sets(sets_literals)), flags, min_len, to_end, reach)
          end
          literals = literals_of(needle)
          if literals
            columns = columns_of(literals)
            if columns
              flags |= Runtime::PREFILTER_SET_LITERALS
              return fixed_fields(Runtime::PREFILTER_LITERALS, @ir.str(Packing.literals_of_sets([columns])), flags, min_len, to_end, reach)
            end
            joined = needle.nil? ? joined_needle(literals) : nil
            return fixed_fields(Runtime::PREFILTER_LITERALS, @ir.str(Packing.literals(literals)), flags, min_len, to_end, reach) if joined.nil?

            needle = joined
          end

          needle = inner_needle if needle.nil?
          head = 0 #: usize
          unless at_position?(needle)
            table = Prefilter.head_bits(@first_bytes[0])
            needle = single_byte if needle.nil?
            if table && !at_position?(needle)
              flags |= Runtime::PREFILTER_HEAD
              flags |= Runtime::PREFILTER_LOOP_BEFORE_NEEDLE if needle && needle.kind != Runtime::PREFILTER_LITERALS && loop_before_needle?(needle)
              head = @ir.str(table)
            end
            units = @first_units
            if table.nil? && units && !at_position?(needle)
              table = Prefilter.head_bits(units[0])
              if table
                flags |= Runtime::PREFILTER_HEAD_BY_UNITS
                head = @ir.str(table)
              end
            end
          end
          kind, str, offset, offset2, min_distance, max_distance = needle_fields(needle)
          {
            kind:, str:, offset:, offset2:, min_distance:, max_distance:, flags:, head:, min_len:, max_to_end: to_end,
            max_reach: reach
          }
        end

        private

        #: (Runtime::prefilter_kind_t kind, u32 str, Runtime::prefilter_flag_t flags, u32 min_len, u32 to_end, u32 reach) -> Runtime::prefilter_t
        def fixed_fields(kind, str, flags, min_len, to_end, reach)
          {
            kind:, str:, offset: 0, offset2: 0, min_distance: 0, max_distance: 0, flags:, head: 0, min_len:,
            max_to_end: to_end, max_reach: reach
          }
        end

        #: (usize? value) -> u32
        def bound(value) = value && value < Runtime::PREFILTER_NO_BOUND ? value : Runtime::PREFILTER_NO_BOUND

        #: () -> u32
        def max_to_end
          max = @lengths.max
          return Runtime::PREFILTER_NO_BOUND if @lengths.end_anchor == :none || max.nil?

          newline = 0 #: usize
          if @lengths.end_anchor == :end_string_loose
            bytes = @lengths.encode(Runtime::NEWLINE)
            newline = bytes.empty? ? C.scheme_info(C.encoding_t(@enc)[:scheme])[:max_len] : bytes.bytesize
          end
          bound(max + newline)
        end

        # --------------------------------------------------------------------
        # The beginnings of the paths
        # --------------------------------------------------------------------

        #: (IR::assertion kind) -> bool
        def starts_with?(kind)
          seen = Array.new(@ir.blocks.size, false)
          queue = [0] #: Array[usize]
          until queue.empty?
            block = queue.pop
            next if seen[block]

            seen[block] = true
            case meets_first(@ir.blocks[block].ops, kind)
            when :reading then return false
            when :assertion then next
            end
            return false unless push_next_blocks(queue, @ir.blocks[block].term)
          end
          true
        end

        #: (Array[IR::op] ops, IR::assertion kind) -> meeting
        def meets_first(ops, kind)
          i = 0 #: usize
          while i < ops.size
            op = ops[i]
            if op.is_a?(IR::Assert) && op.assertion == kind
              return :assertion
            elsif op.is_a?(IR::LookBegin)
              j = Prefilter.look_end_index(ops, i, ops.size)
              return :reading if j.nil?

              i = j
            elsif !Prefilter.zero_width?(op)
              return :reading
            end

            i += 1
          end
          :neither
        end

        # False if the term has no next block.
        #
        #: (Array[usize] queue, IR::term? term) -> bool
        def push_next_blocks(queue, term) # rubocop:disable Naming/PredicateMethod
          case term
          when IR::Goto then queue << term.block
          when IR::Split then term.blocks.each { queue << it }
          when IR::Repeat
            queue << term.body
            queue << term.exit unless @ir.repeats[term.repeat][0].positive?
          when IR::RepeatEnd
            queue << term.head
            queue << term.exit
          when IR::IfSet, IR::IfSetLevel
            queue << term.yes
            queue << term.no
          when IR::NegLook then queue << term.after
          else return false
          end
          true
        end

        # How every path begins with `.*`: `PREFILTER_ONCE` if each `.` reads newlines
        # and has nothing before it, `PREFILTER_NEXT_LINE` if not. If the matching fails
        # from a position, it fails from those up to the next newline, unless a
        # capture around `.*` is referred to.
        #
        #: () -> Runtime::prefilter_flag_t
        def dot_star
          found = false
          once = true
          n = @ir.blocks.size
          seen = Array.new(2 * n, false)
          queue = [[0, false]] #: Array[entered]
          until queue.empty?
            block, line = queue.pop
            index = line ? n + block : block
            next if seen[index]

            seen[index] = true
            dot = dot_star_dot(block)
            if dot
              found = true
              once = false unless dot.is_a?(IR::Any) && !line
              next
            end
            ops = @ir.blocks[block].ops
            return 0 unless ops.all? { before_dot_star?(it) }

            ops.each do |op|
              case op
              when IR::CaptureBegin then return 0 if referenced?(op.group)
              when IR::Assert then line = true
              end
            end
            term = @ir.blocks[block].term
            case term
            when IR::Goto then queue << [term.block, line]
            when IR::Split then term.blocks.each { queue << [it, line] }
            else return 0
            end
          end
          return 0 unless found

          once ? Runtime::PREFILTER_ONCE : Runtime::PREFILTER_NEXT_LINE
        end

        #: (IR::op op) -> bool
        def before_dot_star?(op)
          case op
          when IR::CaptureBegin, IR::Keep then true
          when IR::Assert then op.assertion == :begin_line
          else false
          end
        end

        #: (usize block) -> IR::op?
        def dot_star_dot(block)
          head = @ir.blocks[block]
          term = head.term
          return nil unless head.ops.empty? && term.is_a?(IR::Split) && term.blocks.size == 2

          term.blocks.each do |body|
            ops = @ir.blocks[body].ops
            back = @ir.blocks[body].term
            next unless back.is_a?(IR::Goto) && back.block == block && ops.size == 1

            op = ops[0]
            next unless op.is_a?(IR::Any) || op.is_a?(IR::AnyButNewline)
            next unless predecessors_of(block).size == 2 && predecessors_of(body) == [block]

            return op
          end
          nil
        end

        #: (usize block) -> Array[usize]
        def predecessors_of(block)
          if @predecessors.empty?
            @ir.blocks.size.times { @predecessors << [] }
            @ir.blocks.each_with_index { |b, i| @ir.successors(b.term).each { @predecessors[it] << i } }
          end
          @predecessors[block]
        end

        #: (u32 group) -> bool
        def referenced?(group)
          groups = @referenced
          if groups.nil?
            all = referenced_groups
            @referenced = all
            return all.include?(group)
          end
          groups.include?(group)
        end

        #: () -> Set[u32]
        def referenced_groups
          groups = Set.new #: Set[u32]
          @ir.blocks.each do |b|
            b.ops.each do |op|
              list = IR.back_ref_groups(op)
              @ir.group_lists[list].each { groups << it } unless list.nil?
            end
            term = b.term
            case term
            when IR::IfSet, IR::IfSetLevel then groups << term.group
            end
          end
          groups
        end

        # --------------------------------------------------------------------
        # The needles
        # --------------------------------------------------------------------

        #: () -> Needle?
        def best_needle
          @best = nil
          @best_value = 0
          @lengths.required_blocks.each do |block|
            @rows.of(block).each { consider_row(it) }
          end
          @best
        end

        #: (Rows::Row row) -> void
        def consider_row(row)
          sets = row.sets
          min = row.min
          max = row.max
          if sets.all? { single?(it) }
            consider(Runtime::PREFILTER_LITERAL, sets, 0, sets.size, min, max)
            return
          end

          consider(Runtime::PREFILTER_SETS, sets, 0, [sets.size, MAX_SETS].min, min, max)
          i = 0 #: usize
          while i < sets.size
            j = i
            j += 1 while j < sets.size && single?(sets[j])
            consider(Runtime::PREFILTER_LITERAL, sets, i, j - i, min + i, max.nil? ? nil : max + i) if j > i
            i = j + 1
          end
        end

        # A set of one byte at the position is the table of the first bytes.
        # The sets are copied, as the rows reuse their arrays.
        #
        #: (Runtime::prefilter_kind_t kind, Array[byte_set] sets, usize first, usize size, usize min, usize? max) -> void
        def consider(kind, sets, first, size, min, max)
          value = value_of(kind, sets, first, size)
          return if kind == Runtime::PREFILTER_SETS && size == 1 && zero_distance?(min, max)
          return if max.nil? && value < MIN_UNBOUNDED_VALUE
          return if kind == Runtime::PREFILTER_SETS && value < MIN_SETS_VALUE

          best = @best
          return unless best.nil? || better?(value, size, min, max, best, @best_value)

          @best = Needle.new(kind, sets[first, size], min, max)
          @best_value = value
        end

        #: (Needle? needle) -> bool
        def at_position?(needle)
          return false if needle.nil?

          zero_distance?(needle.min, needle.max)
        end

        #: (usize min, usize? max) -> bool
        def zero_distance?(min, max) = min.zero? && !max.nil? && max.zero?

        #: (u64 value, usize size, usize min, usize? max, Needle best, u64 best_value) -> bool
        def better?(value, size, min, max, best, best_value)
          order = compare_ratios(value, spread(min, max), best_value, spread(best.min, best.max))
          return order.positive? unless order.zero?
          return min < best.min unless min == best.min

          size > best.sets.size
        end

        #: (usize min, usize? max) -> u64
        def spread(min, max) = max.nil? ? 20 : max - min + 1

        # Compares `a / b` with `c / d` exactly, by continued fractions.
        #
        #: (u64 a, u64 b, u64 c, u64 d) -> i32
        def compare_ratios(a, b, c, d)
          q = a / b
          s = c / d
          while q == s
            r = a % b
            t = c % d
            return t.zero? ? 0 : -1 if r.zero?
            return 1 if t.zero?

            a = d
            c = b
            b = t
            d = r
            q = a / b
            s = c / d
          end
          q < s ? -1 : 1
        end

        #: (byte_set set) -> bool
        def single?(set) = set.to_s(2).count('1') == 1

        # Twice for a literal, which a search finds faster.
        #
        #: (Runtime::prefilter_kind_t kind, Array[byte_set] sets, usize first, usize size) -> u64
        def value_of(kind, sets, first, size)
          value = 0 #: u64
          size.times { value += value_of_set(sets[first + it]) }
          kind == Runtime::PREFILTER_LITERAL ? 2 * value : value
        end

        #: (byte_set set) -> u64
        def value_of_set(set)
          count = set.to_s(2).count('1')
          if count == 1
            byte_rank = Prefilter.rank(set.bit_length - 1, @enc)
            return (4 * ONE) + ((255 - byte_rank) * (ONE / 64))
          end

          count < 64 ? (6 * ONE) - log2(count) : 0
        end

        # The binary logarithm of `n`, truncated.
        #
        #: (usize n) -> u64
        def log2(n)
          int = n.bit_length - 1
          x = (n * ONE) >> int #: u64
          result = int #: u64
          FRACTION_BITS.times do
            x = (x * x) >> FRACTION_BITS
            result *= 2
            if x >= 2 * ONE
              x >>= 1
              result += 1
            end
          end
          result
        end

        #: (Needle? needle) -> needle_fields
        def needle_fields(needle)
          return [Runtime::PREFILTER_NONE, 0, 0, 0, 0, 0] if needle.nil?

          min_distance = bound(needle.min)
          max_distance = bound(needle.max)
          return sets_fields(needle.sets, min_distance, max_distance) if needle.kind == Runtime::PREFILTER_SETS
          return [needle.kind, @ir.str(Packing.literals(@inner_literals)), 0, 0, min_distance, max_distance] if needle.kind == Runtime::PREFILTER_LITERALS

          bytes = needle.sets.map { it.bit_length - 1 } #: Array[u8]
          literal = bytes.pack('C*')
          first, second = Prefilter.rarest_pair(literal, 0, literal.bytesize, @enc)
          [Runtime::PREFILTER_LITERAL, @ir.str(literal), first, second, min_distance, max_distance]
        end

        #: (Array[byte_set] sets, u32 min_distance, u32 max_distance) -> needle_fields
        def sets_fields(sets, min_distance, max_distance)
          str = @ir.str(Packing.sets(sets))
          none = sets.size
          rarest = none
          sets.size.times do |i|
            next unless single?(sets[i]) || fold_pair?(sets[i])

            rarest = i if rarest == none || rank_of_set(sets[i]) < rank_of_set(sets[rarest])
          end
          return fold_pair_fields(sets, str, rarest, min_distance, max_distance) if rarest < none && fold_pair?(sets[rarest])

          first = none
          sets.size.times do |i|
            first = i if single?(sets[i]) && (first == none || byte_rank(sets[i]) < byte_rank(sets[first]))
          end
          return [Runtime::PREFILTER_SETS, str, none, none, min_distance, max_distance] if first == none || byte_rank(sets[first]) > MAX_ANCHOR_RANK

          second = first
          sets.size.times do |i|
            next if i == first || !single?(sets[i])

            second = i if second == first || byte_rank(sets[i]) < byte_rank(sets[second])
          end
          [Runtime::PREFILTER_SETS, str, first, second, min_distance, max_distance]
        end

        #: (Array[byte_set] sets, u32 str, usize first, u32 min_distance, u32 max_distance) -> needle_fields
        def fold_pair_fields(sets, str, first, min_distance, max_distance)
          second = first
          sets.size.times do |i|
            next if i == first || !(single?(sets[i]) || fold_pair?(sets[i]))

            second = i if second == first || rank_of_set(sets[i]) < rank_of_set(sets[second])
          end
          [Runtime::PREFILTER_SETS, str, first, second, min_distance, max_distance]
        end

        #: (byte_set set) -> bool
        def fold_pair?(set)
          return false unless set.to_s(2).count('1') == 2

          high = set.bit_length - 1
          diff = high ^ ((set ^ (1 << high)).bit_length - 1)
          diff.nobits?(diff - 1)
        end

        # That of the more common byte.
        #
        #: (byte_set set) -> u8
        def rank_of_set(set)
          high = set.bit_length - 1
          return Prefilter.rank(high, @enc) if single?(set)

          [Prefilter.rank(high, @enc), Prefilter.rank((set ^ (1 << high)).bit_length - 1, @enc)].max
        end

        #: (byte_set set) -> u8
        def byte_rank(set) = Prefilter.rank(set.bit_length - 1, @enc)

        # Nil without a string of case folding, and for a single literal, which
        # `best` finds.
        #
        #: (Needle? best) -> Array[Array[byte_set]]?
        def literals_of_sets(best)
          return nil if @ir.fold_strs.empty? || (!best.nil? && !(best.kind == Runtime::PREFILTER_SETS && zero_distance?(best.min, best.max)))

          finder = SetLiterals.new(@ir, @byte_sets)
          literals = finder.find
          return nil if literals.nil? || !finder.folded
          return nil if !best.nil? && literals.size < 2

          literals
        end

        #: (Array[Array[u8]] literals) -> Array[byte_set]?
        def columns_of(literals)
          shortest = literals[0].size
          longest = literals[0].size
          literals.each do |literal|
            shortest = [shortest, literal.size].min
            longest = [longest, literal.size].max
          end
          return nil if shortest == longest || shortest >= Columns::MAX_LEN

          columns = Columns.new(@ir, @byte_sets).find
          return nil if columns.size <= shortest || value_of(Runtime::PREFILTER_SETS, columns, 0, columns.size) < MIN_SETS_VALUE

          columns
        end

        # The needle of the rarest byte of each of the literals at the beginning,
        # when a literal of one byte makes the first bytes of all of them the
        # check of the literals and they are many, as in `\w:|/`, and the rarest
        # bytes are few. A match has one of them, at the distance of its place in
        # its literal.
        #
        #: (Array[Array[u8]] literals) -> Needle?
        def joined_needle(literals)
          shortest = literals[0].size
          longest = shortest
          literals.each do |literal|
            shortest = [shortest, literal.size].min
            longest = [longest, literal.size].max
          end
          return nil if shortest != 1 || longest == 1

          first = 0 #: byte_set
          literals.each { first |= 1 << it[0] }
          return nil if first.to_s(2).count('1') <= WEAK_BYTES

          set = 0 #: byte_set
          min = longest
          max = 0 #: usize
          literals.each do |literal|
            at = 0 #: usize
            literal.size.times { at = it if Prefilter.rank(literal[it], @enc) < Prefilter.rank(literal[at], @enc) }
            set |= 1 << literal[at]
            min = at if at < min
            max = at if at > max
          end
          return nil if set.to_s(2).count('1') > MAX_SEARCHED_BYTES || zero_distance?(min, max)

          sets = [set] #: Array[byte_set]
          return nil if value_of(Runtime::PREFILTER_SETS, sets, 0, 1) < MIN_SETS_VALUE

          Needle.new(Runtime::PREFILTER_SETS, sets, min, max)
        end

        # --------------------------------------------------------------------
        # The literals at the beginning
        # --------------------------------------------------------------------

        # Nil if `best` is at the position or at no bounded distance, as a
        # search finds it first, and for literals of one byte each when the
        # first bytes are few, which a search finds faster than Teddy.
        #
        #: (Needle? best) -> Array[Array[u8]]?
        def literals_of(best)
          unless best.nil?
            max = best.max
            return nil if max.nil? || max.zero?
          end

          literals = Literals.new(@ir, @byte_sets, nil).find
          return nil if literals.nil? || literals.size < 2

          unless best.nil?
            value = literals_value(literals)
            return nil if value.zero?

            order = compare_ratios(value, 1, value_of(best.kind, best.sets, 0, best.sets.size), spread(best.min, best.max))
            return nil if order <= 0
          end
          return nil if literals.all? { it.size == 1 } && few_first_bytes?

          literals
        end

        # The literals that every match has at a distance, after operations of
        # many bytes, if no row of the required blocks gives a needle.
        #
        #: () -> Needle?
        def inner_needle
          finder = Literals.new(@ir, @byte_sets, @lengths)
          literals = finder.find
          max = finder.max
          return nil if literals.nil? || (!max.nil? && max.zero?)

          value = literals_value(literals)
          return nil if value.zero? || (max.nil? && value < MIN_UNBOUNDED_VALUE)

          if literals.size == 1
            sets = [] #: Array[byte_set]
            literals[0].each { sets << (1 << it) } # rubocop:disable Style/MapIntoArray
            return Needle.new(Runtime::PREFILTER_LITERAL, sets, finder.min, max)
          end
          @inner_literals = literals
          Needle.new(Runtime::PREFILTER_LITERALS, [], finder.min, max)
        end

        #: (Array[Array[u8]] literals) -> u64
        def literals_value(literals)
          weakest = literal_value(literals[0])
          i = 1 #: usize
          while i < literals.size
            weakest = [weakest, literal_value(literals[i])].min
            i += 1
          end
          penalty = 2 * log2(literals.size)
          weakest > penalty ? weakest - penalty : 0
        end

        #: (Array[u8] literal) -> u64
        def literal_value(literal)
          value = 0 #: u64
          literal.each { value += value_of_set(1 << it) }
          2 * value
        end

        #: () -> bool
        def few_first_bytes?
          first = @first_bytes[0]
          return false if first.allbits?(FirstBytes::ALL_BYTES)

          (first & FirstBytes::ALL_BYTES).to_s(2).count('1') <= MAX_SEARCHED_BYTES
        end

        # --------------------------------------------------------------------
        # The loop before the needle
        # --------------------------------------------------------------------

        #: (Needle? needle) -> bool
        def loop_before_needle?(needle)
          return false if needle.nil? || !needle.max.nil?

          after = loop_exit(@first_bytes[0] & FirstBytes::ALL_BYTES)
          after.nil? ? false : reads_first?(after, needle.sets)
        end

        #: (byte_set bytes) -> u32?
        def loop_exit(bytes)
          block = 0 #: usize
          seen = Set.new #: Set[usize]
          until seen.include?(block)
            seen << block
            return nil unless @ir.blocks[block].ops.all? { loop_op?(it, bytes) }

            term = @ir.blocks[block].term
            case term
            when IR::Goto then block = term.block
            when IR::Split
              return nil unless term.blocks.size == 2

              first = term.blocks[0]
              second = term.blocks[1]
              return nil if first == second
              return second if loop_body?(first, block, bytes)
              return first if loop_body?(second, block, bytes)

              return nil
            else return nil
            end
          end
          nil
        end

        #: (usize body, usize head, byte_set bytes) -> bool
        def loop_body?(body, head, bytes)
          ops = @ir.blocks[body].ops
          back = @ir.blocks[body].term
          return false unless back.is_a?(IR::Goto) && back.block == head && ops.all? { loop_op?(it, bytes) }

          reads = 0 #: usize
          ops.each { reads += 1 unless Prefilter.zero_width?(it) }
          reads == 1
        end

        #: (IR::op op, byte_set bytes) -> bool
        def loop_op?(op, bytes)
          return true if Prefilter.zero_width?(op)
          return false unless op.is_a?(IR::CharSet)

          sets = @byte_sets.of_set(op.set)
          sets.size == 1 && bytes.allbits?(sets[0])
        end

        #: (usize block, Array[byte_set] sets) -> bool
        def reads_first?(block, sets)
          k = 0 #: usize
          seen = Set.new #: Set[usize]
          current = block #: u32?
          while current && !seen.include?(current)
            seen << current
            ops = @ir.blocks[current].ops
            i = 0 #: usize
            while i < ops.size
              j = Prefilter.next_read(ops, i)
              return false if j.nil?
              break if j == ops.size

              read, all = @byte_sets.of(ops[j], sets.size - k)
              read.each do |set|
                return false unless sets[k].allbits?(set)

                k += 1
                return true if k == sets.size
              end
              return false unless all

              i = j + 1
            end
            current = Prefilter.next_block(@ir, @ir.blocks[current].term)
          end
          false
        end

        # --------------------------------------------------------------------
        # The first bytes
        # --------------------------------------------------------------------

        #: () -> Needle?
        def single_byte
          first = @first_bytes[0]
          return nil if first.anybits?(FirstBytes::END_OF_STRING)

          bytes = first & FirstBytes::ALL_BYTES
          bytes.to_s(2).count('1') == 1 ? Needle.new(Runtime::PREFILTER_LITERAL, [bytes], 0, 0) : nil
        end
      end
    end
  end
end
