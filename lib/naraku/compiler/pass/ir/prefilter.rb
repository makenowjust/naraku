# frozen_string_literal: true

module Naraku
  class Compiler
    # The prefilter of a program (`ink_prefilter_t`): conditions at the
    # positions from which the matching may succeed, which a search checks
    # before it tries a position. They are made from the paths of the pattern
    # to a match (`Lengths`):
    #
    # - if every path has `\A` or `\G` before it reads anything, the matching
    #   may succeed only from that position; with `^`, only from the
    #   beginning of a line;
    # - if every path reads some characters of known bytes (strings,
    #   characters of sets of one character, characters of sets of characters
    #   of one byte, and strings under `i` whose characters fold from
    #   characters of the same length alone), only from a position from
    #   which, at a distance, the bytes in a row are in the sets of the bytes
    #   that they may read (the needle): the one of the rows that it rules out
    #   the most positions by (`Reader#better?`);
    # - if each path reads some known bytes first, only from a position where
    #   one of them begins (a set of literals, `Literals#find`), if they rule
    #   out more positions than the needle, which is not where the matching
    #   begins nor at no bounded distance, and are not literals of one byte
    #   each that a search finds faster by the table of the first bytes below
    #   (`Reader#few_first_bytes?`);
    # - unless the needle is where the matching begins, only from a position
    #   whose byte (or the end of the string) is in the set of the first bytes
    #   of the pattern (`FirstBytes`), if it is not all of them; and if every
    #   path begins with a loop of characters of one byte in that set, right
    #   before the needle, only from the run of those bytes before a needle
    #   (`Reader#loop_before_needle?`);
    # - only from where the least bytes of a match are left, and, if every
    #   match ends at the end of the string (`\z` or `\Z`), from where the most
    #   bytes of a match reach it;
    # - if every path begins with `.*`, a search goes on after a failed try
    #   from after the next newline, or stops if `.` reads it.
    #
    # The operations that read nothing (the assertions, the boundaries, the
    # captures, `\K`, and the lookarounds) are skipped in the rows: they do
    # not move the position, and the matching after them reads the characters
    # after them there. The contents of a lookahead are rows from its
    # position.
    #
    # How many positions a needle rules out is a guess, from how rare its
    # bytes are: its value in bits (`Reader#value_of_set`), as a number of a
    # fixed point (`Reader::ONE` is a bit), exact but for the logarithms,
    # which are truncated. The values and their ratios are compared exactly,
    # so that the Ruby and the C choose the same prefilter.
    #
    # It is translated to C (kikyo/README.md). The class that reads the
    # paths is `Reader`: a class `Prefilter` would have the names of C of the
    # prefilter of the engine (`ink_prefilter_t`).
    module Prefilter # :nodoc:
      # @rbs!
      #   # The fields of the prefilter (`ink_prefilter_t`), in their order.
      #   %a{fields: kind str offset offset2 min_distance max_distance flags head min_len max_to_end}
      #   type fields = [u32, u32, u32, u32, u32, u32, u32, u32, u32, u32]
      #
      #   # A set of bytes: the bit of each byte (and not that of the end).
      #   type byte_set = FirstBytes::byte_set
      #
      #   # The sets of the bytes that an operation reads (`ByteSets#of`), and
      #   # whether they are all that it reads.
      #   %a{fields: sets all}
      #   type known = [Array[byte_set], bool]

      # The prefilter of the IR of a pattern, of the first bytes of its
      # blocks.
      #
      #: (IR ir, C::Encoding enc, FirstBytes first_bytes) -> fields
      def self.of(ir, enc, first_bytes) = Reader.new(ir, enc, first_bytes).fields

      # The prefilter that rules nothing out (that of a program without the
      # optimizations).
      #
      #: () -> fields
      def self.none = [Internal::PREFILTER_NONE, 0, 0, 0, 0, 0, 0, 0, 0, Internal::PREFILTER_NO_BOUND]

      # Whether the operation reads nothing and moves nowhere.
      #
      #: (IR::op op) -> bool
      def self.zero_width?(op)
        case op
        when IR::Assert, IR::Peek, IR::WordBoundary, IR::NotWordBoundary, IR::GraphemeBoundary, IR::NotGraphemeBoundary,
             IR::CaptureBegin, IR::CaptureEnd, IR::Keep, IR::RepeatInit, IR::AtomicBegin, IR::AtomicEnd
          true
        else false
        end
      end

      # The index of the end of the positive lookaround that the operation
      # `i` of `ops` begins, if it is before the operation `stop`.
      #
      #: (Array[IR::op] ops, usize i, usize stop) -> usize?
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

      # The block of the IR where a row goes on after a terminator, or nil:
      # after a move, the first iteration of a repetition that has one, or
      # after a negative lookaround (where the matching goes on at the
      # position).
      #
      #: (IR ir, IR::term? term) -> usize?
      def self.next_block(ir, term)
        case term
        when IR::Goto then term.block
        when IR::Repeat then ir.repeats[term.repeat][0].positive? ? term.body : nil
        when IR::NegLook then term.after
        end
      end

      # The sets of the bytes that the operations of the IR read, where they
      # are known.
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

        # The sets of the bytes that the operation reads (none if it reads none
        # of known bytes), the first `max` of them at most, and whether they
        # are all that it reads.
        #
        #: (IR::op op, usize max) -> known
        def of(op, max)
          sets = [] #: Array[byte_set]
          all = append(sets, op, max)
          [sets, all]
        end

        # Adds the sets of `of` to `sets`, and returns whether they are all
        # that the operation reads.
        #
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

        # The sets of the bytes of a character of the set `set` (none if it is
        # not one of them): the bytes of the character of a set of one, or the
        # bytes of a set of characters of one byte. The code 0 is out of them,
        # as an invalid byte sequence is read as it.
        #
        #: (usize set) -> Array[byte_set]
        def of_set(set)
          sets = [] #: Array[byte_set]
          append_set(sets, set)
          sets
        end

        # Adds the sets of `of_set` to `sets`.
        #
        #: (Array[byte_set] sets, usize set) -> void
        def append_set(sets, set)
          ranges = @ir.sets[set]
          return if ranges.empty? || ranges[0].first.zero?

          if ranges.size == 1 && ranges[0].first == ranges[0].last
            char = encode(ranges[0].first)
            append_bytes(sets, char, char.bytesize)
            return
          end
          return unless ascii_compatible? && ranges.last.last <= 0x7F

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

        # The bytes of the code, or none where the encoding has no character of
        # it.
        #
        #: (u32 code) -> String
        def encode(code)
          result, bytes = C.scheme_encode(C.encoding_t(@enc)[:scheme], code, C::SCHEME_MAX_CHAR_LEN)
          result[:status] == C::ENCODE_OK ? bytes : ''
        end

        private

        # Whether the encoding is compatible with ASCII.
        #
        #: () -> bool
        def ascii_compatible? = C.scheme_info(C.encoding_t(@enc)[:scheme])[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE)

        # Adds the set of each byte of the first `max` bytes of the bytes at
        # most to `sets`.
        #
        #: (Array[byte_set] sets, String bytes, usize max) -> void
        def append_bytes(sets, bytes, max)
          [bytes.bytesize, max].min.times { sets << (1 << bytes.getbyte(it)) }
        end

        # Adds the sets of the bytes of the characters that the string after
        # the case folding `fold_str` by the case folding `fold` (of the IR)
        # reads to `sets`, while the characters that fold to each of its codes
        # are of the same length, and none folds to codes from it on, more
        # than one, the first `max` of them at most; and returns whether they
        # are those of all the codes.
        #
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

        # The bytes of the characters that fold to the code `i` of the string,
        # if they are of the same length and none folds to its codes from it
        # on, more than one; otherwise none.
        #
        #: (usize fold_str, usize fold, usize i) -> Array[String]
        def fold_variants(fold_str, fold, i)
          return [] if @ir.fold_strs[fold_str][i].zero?

          options = @lengths.fold_options(fold_str, fold, i)
          return [] if options.empty? || options.any? { |n, bytes| n > 1 || bytes.empty? }

          encoded = [] #: Array[String]
          options.each { encoded << it[1] } # rubocop:disable Style/MapIntoArray
          encoded.all? { it.bytesize == encoded[0].bytesize } ? encoded : []
        end
      end

      # The rows of the bytes that every path reads (`of`).
      class Rows
        # A row of the bytes that every path reads: the sets of the bytes, and
        # the least and the most bytes from the position to it.
        Row = Data.define(
          :sets, #: Array[byte_set]
          :min, #: usize
          :max #: usize?
        )

        # A scan that waits for the end of a positive lookahead in its
        # operations (`scan`): the index of the operation after the
        # lookahead, the index where the scan stops, its position, and its
        # row (the sets, and their position).
        Frame = Data.define(
          :resume, #: usize
          :stop, #: usize
          :pos, #: Lengths::length
          :row, #: Array[byte_set]
          :row_pos #: Lengths::length
        )

        # The most sets of a row, the bytes of a needle: a longer needle rules
        # out few more positions (its first bytes have bytes rare enough, and
        # where they are without the rest, the matching from there reads the
        # rest, which takes about as long as a search for it would). A row
        # ends there, and so does its scan, so that the rows from the blocks
        # of a chain, each to the end of the pattern, take time and space in
        # the number of the blocks, not in its square.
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
          # Whether each block is one that every path to a match goes through.
          @required = Array.new(ir.blocks.size, false)
          lengths.required_blocks.each { @required[it] = true }
          # The rows of a block (`of`), the row being read, and whether a row
          # has reached `MAX_ROW_LEN` sets (which ends the scan).
          @rows = []
          @row = []
          @row_pos = [0, 0]
          @full = false
          # The arrays of the rows that `of` gave before, emptied: the rows of
          # each block are made in them, so that the scans of all the blocks
          # take the space of the rows of one, not of all.
          @spare = []
          # The scans that wait for the ends of the positive lookaheads
          # (`scan`), and the number of the scan of `of` that read each block
          # last (`@scans` is that of the last).
          @frames = []
          @scanned = Array.new(ir.blocks.size, 0)
          @scans = 0
        end

        # The rows of the bytes that every path reads from the beginning of
        # the block (if it is out of the lookarounds), and on, until one has
        # `MAX_ROW_LEN` sets, or until a block whose own rows these would be
        # (`own_rows?`). They are those of the block until the next call:
        # their arrays are those of the rows of the next.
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
          current = block #: usize?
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

        # Empties the rows that `of` gave before, with their arrays kept for
        # the next rows.
        #
        #: () -> void
        def recycle_rows
          until @rows.empty?
            sets = @rows.last.sets
            sets.pop until sets.empty?
            @spare << sets
            @rows.pop
          end
        end

        # An empty array for a row.
        #
        #: () -> Array[byte_set]
        def new_row
          return [] if @spare.empty?

          @spare.pop
        end

        # Whether the rows from the beginning of the block at the position
        # `pos`, after a row has ended, are those of the block: it is one that
        # every path to a match goes through, out of the lookarounds, and
        # `pos` is its distance. Its own rows are read too (the prefilter
        # reads those of each such block), so a scan from a block before it
        # ends there: the scans of the blocks of a chain, each to the end of
        # the pattern, would take time in the square of their number.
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

        # Scans the operations from the position `pos` (`[min, max]`), adding
        # the bytes that they read to the row and the rows that end to the
        # rows; returns the position after them, or nil if they leave the
        # position unknown (in a lookaround that goes on in another block).
        # The contents of a positive lookahead are a row of their own from its
        # position, which ends at their end (or where one in them goes on
        # after it): the scan around it waits for it on a stack, and goes on
        # after it from its position. A lookbehind is skipped. A row that
        # reaches `MAX_ROW_LEN` sets ends the scan (nil), and the rows of the
        # positive lookaheads that it is in, from the innermost.
        #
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

        # Goes on with the row of the scan of the frame, after the row of the
        # lookahead has ended (the array of that is kept for the next rows).
        #
        #: (Frame frame) -> void
        def resume_row(frame)
          @spare << @row
          @row = frame.row
          @row_pos = frame.row_pos
        end

        # Adds the sets of the bytes that the operation reads to the row, and
        # returns the position after it; or ends the row at `MAX_ROW_LEN` sets
        # (`@full`).
        #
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

        # Ends the row: a row of the rows, if it has sets, and the next in
        # another array.
        #
        #: () -> void
        def flush
          return if @row.empty?

          min, max = @row_pos
          @rows << Row.new(@row, min, max)
          @row = new_row
        end
      end

      # The literals that every match begins with (`find`).
      class Literals
        # @rbs!
        #   # A place where the literals go on: a block, the index of an
        #   # operation of it, and the bytes read before it.
        #   %a{fields: block index prefix}
        #   type literal_place = [usize, usize, Array[u8]]

        # The most literals of a set of literals (`INK_TEDDY_MAX_LITERALS`),
        # and the most bytes of each.
        MAX_LITERALS = 64 #: usize
        MAX_LITERAL_LEN = 16 #: usize

        # The most places on the paths where the literals are looked for.
        MAX_LITERAL_STATES = 4096 #: usize

        # @rbs @ir: IR
        # @rbs @byte_sets: ByteSets
        # @rbs @stack: Array[literal_place]
        # @rbs @literals: Array[Array[u8]]
        # @rbs @spelled: Array[Array[u8]]

        #: (IR ir, ByteSets byte_sets) -> void
        def initialize(ir, byte_sets)
          @ir = ir
          @byte_sets = byte_sets
          # The places where the paths go on, and the literals where they end.
          @stack = [[0, 0, []]]
          @literals = []
          # The bytes that `spell` makes, read before it is called again.
          @spelled = []
        end

        # The literals that every match begins with: the known bytes that each
        # path reads first (at most `MAX_LITERAL_LEN` of them), but those that
        # another one begins; nil if a path may read no known byte first. On a
        # path, the operations that read nothing and the lookarounds are
        # skipped; a string adds its bytes, and a character of a set or of a
        # string under `i` (`ByteSets#of`) those of the character, a path for
        # each byte that it may read there; the path goes on after a move,
        # into the first iteration of a repetition that has one, after a
        # negative lookaround, and into each branch of a choice. While the
        # paths would be more than `MAX_LITERALS`, each ends where it would
        # branch.
        #
        # A place is reached again only at the beginning of a block where the
        # paths join (`joins`): elsewhere the paths to it are one, as a path
        # that branches goes on with other bytes in each branch. So only those
        # places are kept to be skipped when they are reached again, and the
        # others are counted.
        #
        #: () -> Array[Array[u8]]?
        def find
          joined = joins
          seen = Set.new #: Set[literal_place]
          count = 0 #: usize
          until @stack.empty?
            place = @stack.pop
            block, i, prefix = place
            at_join = i.zero? && joined[block]
            next if at_join && seen.include?(place)
            return nil if count == MAX_LITERAL_STATES

            count += 1
            seen << place if at_join
            paths(block, i, prefix, MAX_LITERALS - @literals.size - @stack.size)
            # A path may read no known byte first: its literal is empty (the
            # literals that a place adds are of one length).
            return nil if !@literals.empty? && @literals.last.empty?
          end
          # The literals of the same length are kept in any order.
          kept = [] #: Array[Array[u8]]
          @literals.uniq.sort_by(&:size).each do |literal|
            kept << literal unless kept.any? { begins_with?(literal, it) }
          end
          kept
        end

        private

        # Whether the paths may join at the beginning of each block: it is
        # entered by two edges or more that they go on by (`paths_after`), or
        # it is the first block, where they begin, and is entered by one.
        #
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

        # The paths from the operation `i` of the block, after the bytes
        # `prefix`, into at most `budget` paths: the places where they go on,
        # added to the stack, or their literals (empty if a path may read no
        # known byte first), added to the literals.
        #
        #: (usize block, usize i, Array[u8] prefix, usize budget) -> void
        def paths(block, i, prefix, budget)
          ops = @ir.blocks[block].ops
          while i < ops.size
            op = ops[i]
            if op.is_a?(IR::LookBegin)
              j = Prefilter.look_end_index(ops, i, ops.size)
              if j.nil?
                @literals << prefix
                return
              end

              i = j + 1
            elsif Prefilter.zero_width?(op)
              i += 1
            else
              sets, all = @byte_sets.of(op, MAX_LITERAL_LEN + 1 - prefix.size)
              complete = spell(prefix, sets, budget)
              unless complete && all
                @spelled.each { @literals << it }
                return
              end
              if @spelled.size > 1
                @spelled.each { @stack << [block, i + 1, it] }
                return
              end

              prefix = @spelled[0]
              i += 1
            end
          end
          paths_after(@ir.blocks[block].term, prefix, budget)
        end

        # The paths after the terminator `term` (see `paths`).
        #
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
          # A path to a failure is not one to a match.
          else @literals << prefix unless term.is_a?(IR::Fail)
          end
        end

        # The bytes `prefix` with each byte of each set of the bytes `sets` in
        # turn, while they are at most `budget` and `MAX_LITERAL_LEN` bytes,
        # into `@spelled` (`prefix` itself if they are with no set), and
        # whether they are with all the sets. They are counted first, and then
        # each is made once, in the order of their bytes.
        #
        #: (Array[u8] prefix, Array[byte_set] sets, usize budget) -> bool
        def spell(prefix, sets, budget)
          @spelled.clear
          # The bytes of each set that they are with.
          choices = [] #: Array[Array[u8]]
          count = 1 #: usize
          complete = true
          k = 0 #: usize
          while k < sets.size
            bytes = [] #: Array[u8]
            256.times { bytes << it if sets[k].anybits?(1 << it) }
            if prefix.size + choices.size == MAX_LITERAL_LEN || count * bytes.size > budget
              complete = false
              k = sets.size
            else
              count *= bytes.size
              choices << bytes
              k += 1
            end
          end
          if choices.empty?
            @spelled << prefix
            return complete
          end

          # The index of the byte of each set in the next bytes.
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

      # The paths of the IR, read for the conditions of the prefilter.
      class Reader
        # @rbs!
        #   # The kind of a needle: a literal (its sets each of one byte), or
        #   # sets of bytes.
        #   type needle_kind = :literal | :sets
        #
        #   # The fields of the needle of the prefilter (`needle_fields`).
        #   %a{fields: kind str offset offset2 min_distance max_distance}
        #   type needle_fields = [u32, u32, u32, u32, u32, u32]
        #
        #   # What the operations of a block meet first (`meets_first`): the
        #   # assertion, an operation that reads, or neither of them.
        #   type meeting = :assertion | :reading | :neither
        #
        #   # How every path begins with `.*` (`dot_star`).
        #   type dot_star = :none | :once | :next_line
        #
        #   # A block on a path from the beginning (`dot_star`), and whether `^`
        #   # is before it.
        #   %a{fields: block line}
        #   type entered = [usize, bool]

        # A needle: its kind, the sets of its bytes, and the least and the most
        # bytes (nil for no bound) from the position to it.
        Needle = Data.define(
          :kind, #: needle_kind
          :sets, #: Array[byte_set]
          :min, #: usize
          :max #: usize?
        )

        # The most sets of the bytes of a needle of sets (those at its
        # beginning are a condition too).
        MAX_SETS = 32 #: usize

        # The bits of the fraction of the values, and a bit.
        FRACTION_BITS = 30 #: usize
        ONE = 1 << FRACTION_BITS #: u64

        # The least value of a needle at no bounded distance: a search finds
        # it only to know that it is still there after a position.
        MIN_UNBOUNDED_VALUE = 8 * ONE #: u64

        # The least value of a needle of sets: a search for sets of many bytes
        # each is slower than one for the first bytes alone.
        MIN_SETS_VALUE = 4 * ONE #: u64

        # The bytes from the most common in the strings to the less common:
        # the space and the letters of English text by their frequency. The
        # other bytes are ranked by `rank`.
        COMMON = ' etaoinshrdlcumwfgypbvkjxqz' #: String

        # The most bytes of the table of the first bytes that a search finds by
        # `memchr` or by SIMD instead of the table.
        MAX_SEARCHED_BYTES = 3 #: usize

        # @rbs @ir: IR
        # @rbs @enc: C::Encoding
        # @rbs @first_bytes: FirstBytes
        # @rbs @lengths: Lengths
        # @rbs @byte_sets: ByteSets
        # @rbs @rows: Rows
        # @rbs @predecessors: Array[Array[usize]]
        # @rbs @best: Needle?
        # @rbs @best_value: u64

        #: (IR ir, C::Encoding enc, FirstBytes first_bytes) -> void
        def initialize(ir, enc, first_bytes)
          @ir = ir
          @enc = enc
          @first_bytes = first_bytes
          @lengths = Lengths.new(ir, enc)
          @byte_sets = ByteSets.new(ir, enc, @lengths)
          @rows = Rows.new(ir, @lengths, @byte_sets)
          # The blocks that go to each block, made when they are first read.
          @predecessors = []
          # The best needle so far, and its value (`best_needle`).
          @best = nil
          @best_value = 0
        end

        # The fields of the prefilter.
        #
        #: () -> fields
        def fields
          min_len = bound(@lengths.min)
          to_end = max_to_end
          return [Internal::PREFILTER_BEGIN_STRING, 0, 0, 0, 0, 0, 0, 0, min_len, to_end] if starts_with?(:begin_string)
          return [Internal::PREFILTER_BEGIN_MATCHING, 0, 0, 0, 0, 0, 0, 0, min_len, to_end] if starts_with?(:begin_matching)

          flags = 0 #: u32
          flags |= Internal::PREFILTER_LINE_HEAD if starts_with?(:begin_line)
          case dot_star
          when :once then flags |= Internal::PREFILTER_ONCE
          when :next_line then flags |= Internal::PREFILTER_NEXT_LINE
          end
          needle = best_needle
          literals = literals_of(needle)
          return [Internal::PREFILTER_LITERALS, @ir.str(pack_literals(literals)), 0, 0, 0, 0, flags, 0, min_len, to_end] if literals

          head = 0 #: usize
          unless at_position?(needle)
            table = head_table
            needle = single_byte(table) if needle.nil?
            if table && !at_position?(needle)
              flags |= Internal::PREFILTER_HEAD
              flags |= Internal::PREFILTER_LOOP_BEFORE_NEEDLE if loop_before_needle?(needle)
              head = @ir.str(table)
            end
          end
          kind, str, offset, offset2, min_distance, max_distance = needle_fields(needle)
          [kind, str, offset, offset2, min_distance, max_distance, flags, head, min_len, to_end]
        end

        private

        # The value, or `PREFILTER_NO_BOUND` if there is none or it is not
        # below it.
        #
        #: (usize? value) -> u32
        def bound(value) = value && value < Internal::PREFILTER_NO_BOUND ? value : Internal::PREFILTER_NO_BOUND

        # If every match ends at the end of the string, the most bytes from
        # where it is tried to the end (with those of a newline before it for
        # `\Z`).
        #
        #: () -> u32
        def max_to_end
          max = @lengths.max
          return Internal::PREFILTER_NO_BOUND if @lengths.end_anchor == :none || max.nil?

          newline = 0 #: usize
          if @lengths.end_anchor == :end_string_loose
            bytes = @byte_sets.encode(0x0A)
            newline = bytes.empty? ? C.scheme_info(C.encoding_t(@enc)[:scheme])[:max_len] : bytes.bytesize
          end
          bound(max + newline)
        end

        # --------------------------------------------------------------------
        # The beginnings of the paths
        # --------------------------------------------------------------------

        # Whether every path from the beginning of the pattern meets the
        # assertion `kind` before it reads anything.
        #
        #: (IR::assertion kind) -> bool
        def starts_with?(kind)
          seen = Set.new #: Set[usize]
          queue = [0] #: Array[usize]
          until queue.empty?
            block = queue.pop
            next if seen.include?(block)

            seen << block
            case meets_first(@ir.blocks[block].ops, kind)
            when :reading then return false
            when :assertion then next
            end

            nexts = next_blocks(@ir.blocks[block].term)
            return false if nexts.nil?

            nexts.each { queue << it }
          end
          true
        end

        # What the operations meet first: the assertion `kind`, an operation
        # that reads, or neither of them.
        #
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

        # The blocks where the matching may go on after a terminator before it
        # reads anything, or nil if it may read or go elsewhere.
        #
        #: (IR::term? term) -> Array[usize]?
        def next_blocks(term)
          case term
          when IR::Goto then [term.block]
          when IR::Split then term.blocks
          when IR::Repeat then @ir.repeats[term.repeat][0].positive? ? [term.body] : [term.body, term.exit]
          when IR::RepeatEnd then [term.head, term.exit]
          when IR::IfSet, IR::IfSetLevel then [term.yes, term.no]
          when IR::NegLook then [term.after]
          end
        end

        # How every path begins with `.*` (`dot_star_dot`): `:once` if each
        # `.` reads newlines and has nothing before it, `:next_line` if not;
        # `:none` if a path does not begin with one (after captures that are
        # not referred to, `\K` and `^`).
        #
        # If the matching fails from a position, `.*` there reads up to the
        # next newline (or to the end, if it reads newlines) in every way that
        # it does from a position after it: the matching fails from those too.
        # The captures around it begin at the position, and must not be
        # referred to. Before `.*` that reads newlines, `^` lets the matching
        # fail from a position but succeed from a later beginning of a line,
        # which is after the next newline.
        #
        #: () -> dot_star
        def dot_star
          referenced = referenced_groups
          found = false
          once = true
          seen = Set.new #: Set[entered]
          queue = [[0, false]] #: Array[entered]
          until queue.empty?
            entry = queue.pop
            next if seen.include?(entry)

            seen << entry
            block, line = entry
            dot = dot_star_dot(block)
            if dot
              found = true
              once = false unless dot.is_a?(IR::Any) && !line
              next
            end
            @ir.blocks[block].ops.each do |op|
              case op
              when IR::CaptureBegin then return :none if referenced.include?(op.group)
              when IR::Keep then next
              when IR::Assert
                return :none unless op.assertion == :begin_line

                line = true
              else return :none
              end
            end
            term = @ir.blocks[block].term
            case term
            when IR::Goto then queue << [term.block, line]
            when IR::Split then term.blocks.each { queue << [it, line] }
            else return :none
            end
          end
          return :none unless found

          once ? :once : :next_line
        end

        # The operation of `.` (`IR::Any` or `IR::AnyButNewline`) of a loop of
        # `.*` (greedy or not) that begins at the block, or nil if it is not
        # one.
        #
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
            # Entered from one block, and from its body.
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

        # The groups that a back reference or a condition refers to.
        #
        #: () -> Set[u32]
        def referenced_groups
          groups = Set.new #: Set[u32]
          @ir.blocks.each do |b|
            b.ops.each do |op|
              case op
              when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack, IR::BackRefLevel,
                   IR::BackRefLevelBack, IR::BackRefLevelFold, IR::BackRefLevelFoldBack
                @ir.group_lists[op.groups].each { groups << it }
              end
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

        # The needle that rules out the most positions, or nil; the first of
        # them, of the least bytes from the position, of the most sets. A
        # needle of a set of one byte at the position is not one (the table of
        # the first bytes is the same), nor one below `MIN_UNBOUNDED_VALUE` at
        # no bounded distance, nor one of sets below `MIN_SETS_VALUE`.
        #
        #: () -> Needle?
        def best_needle
          @best = nil
          @best_value = 0
          @lengths.required_blocks.each do |block|
            @rows.of(block).each { consider_row(it) }
          end
          @best
        end

        # Takes the best of the needles of a row (`consider`): the row (its
        # first `MAX_SETS` sets, if they are not all of one byte), and its rows
        # of single bytes.
        #
        #: (Rows::Row row) -> void
        def consider_row(row)
          sets = row.sets
          min = row.min
          max = row.max
          if sets.all? { single?(it) }
            consider(:literal, sets, 0, sets.size, min, max)
            return
          end

          consider(:sets, sets, 0, [sets.size, MAX_SETS].min, min, max)
          i = 0 #: usize
          while i < sets.size
            j = i
            j += 1 while j < sets.size && single?(sets[j])
            consider(:literal, sets, i, j - i, min + i, max.nil? ? nil : max + i) if j > i
            i = j + 1
          end
        end

        # Takes the needle of the kind `kind`, of the `size` sets of `sets`
        # from `first`, at `min` to `max` bytes from the position, as the best
        # (`@best`, a copy of its sets, as the arrays of the rows are made
        # again), if it rules out more positions than the best so far
        # (`better?`).
        #
        #: (needle_kind kind, Array[byte_set] sets, usize first, usize size, usize min, usize? max) -> void
        def consider(kind, sets, first, size, min, max)
          value = value_of(kind, sets, first, size)
          return if kind == :sets && size == 1 && zero_distance?(min, max)
          return if max.nil? && value < MIN_UNBOUNDED_VALUE
          return if kind == :sets && value < MIN_SETS_VALUE

          best = @best
          return unless best.nil? || better?(value, size, min, max, best, @best_value)

          @best = Needle.new(kind, sets[first, size], min, max)
          @best_value = value
        end

        # Whether the needle is where the matching begins (none is not).
        #
        #: (Needle? needle) -> bool
        def at_position?(needle)
          return false if needle.nil?

          zero_distance?(needle.min, needle.max)
        end

        # Whether the distances from `min` to `max` are only 0.
        #
        #: (usize min, usize? max) -> bool
        def zero_distance?(min, max) = min.zero? && !max.nil? && max.zero?

        # Whether a needle of the value `value`, of `size` sets at `min` to
        # `max` bytes from the position, rules out more positions than the
        # needle `best` of the value `best_value`: its value divided by the
        # number of the distances from the position to it (`spread`), compared
        # exactly; then whether it is as many and nearer to the position, or
        # as near and of more sets.
        #
        #: (u64 value, usize size, usize min, usize? max, Needle best, u64 best_value) -> bool
        def better?(value, size, min, max, best, best_value)
          order = compare_ratios(value, spread(min, max), best_value, spread(best.min, best.max))
          return order.positive? unless order.zero?
          return min < best.min unless min == best.min

          size > best.sets.size
        end

        # The number of the distances from `min` to `max` bytes from the
        # position (20 if they are not bounded, a guess).
        #
        #: (usize min, usize? max) -> u64
        def spread(min, max) = max.nil? ? 20 : max - min + 1

        # Compares `a / b` with `c / d` (`b` and `d` positive) exactly: -1, 0
        # or 1. The integer parts first, then the fractions left, `r / b` and
        # `t / d`, as their inverses in the other order (`d / t` with `b /
        # r`), whose denominators are less.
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

        # How rare the bytes of a needle of the kind `kind`, of the `size` sets
        # of `sets` from `first`, are in the strings (a guess), in bits: twice
        # for a literal, which a search finds faster.
        #
        #: (needle_kind kind, Array[byte_set] sets, usize first, usize size) -> u64
        def value_of(kind, sets, first, size)
          value = 0 #: u64
          size.times { value += value_of_set(sets[first + it]) }
          kind == :literal ? 2 * value : value
        end

        # How rare the bytes of a set are (a guess), in bits: 4 and more for a
        # byte, by its rank (`rank`); for more bytes, 6 less the bits of their
        # number, and 0 for 64 bytes or more.
        #
        #: (byte_set set) -> u64
        def value_of_set(set)
          count = set.to_s(2).count('1')
          if count == 1
            byte_rank = rank(set.bit_length - 1)
            return (4 * ONE) + ((255 - byte_rank) * (ONE / 64))
          end

          count < 64 ? (6 * ONE) - log2(count) : 0
        end

        # The binary logarithm of `n` (positive), truncated: the bits of its
        # integer part, of the bit length of `n`, then those of its fraction
        # one by one: `x` is `n` divided by the power of 2 of the bits so far,
        # from 1 to below 2, and its square is 2 or more for a bit 1 (and is
        # halved then).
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

        # The fields of the needle: `[kind, str, offset, offset2, min_distance,
        # max_distance]`. A search for a literal looks for its rarest byte and
        # the next rarest at another offset together (`offset` and `offset2`).
        #
        #: (Needle? needle) -> needle_fields
        def needle_fields(needle)
          return [Internal::PREFILTER_NONE, 0, 0, 0, 0, 0] if needle.nil?

          min_distance = bound(needle.min)
          max_distance = bound(needle.max)
          return [Internal::PREFILTER_SETS, @ir.str(pack_sets(needle.sets)), 0, 0, min_distance, max_distance] if needle.kind == :sets

          bytes = [] #: Array[u8]
          needle.sets.each { bytes << (it.bit_length - 1) } # rubocop:disable Style/MapIntoArray
          offsets = [] #: Array[usize]
          bytes.size.times { offsets << it }
          offsets.sort_by! { [rank(bytes[it]), it] }
          offset2 = offsets.size > 1 ? offsets[1] : offsets[0]
          [Internal::PREFILTER_LITERAL, @ir.str(bytes.pack('C*')), offsets[0], offset2, min_distance, max_distance]
        end

        # The sets as a string: 32 bytes each, the bit `b % 8` of the byte `b /
        # 8` for the byte `b`.
        #
        #: (Array[byte_set] sets) -> String
        def pack_sets(sets)
          bytes = [] #: Array[u8]
          sets.each do |set|
            32.times do |k|
              byte = 0 #: u8
              # The bits of the byte `k`, from the highest.
              8.times do |j|
                byte *= 2
                byte += 1 if set.anybits?(1 << ((8 * k) + 7 - j))
              end
              bytes << byte
            end
          end
          bytes.pack('C*')
        end

        # --------------------------------------------------------------------
        # The literals at the beginning
        # --------------------------------------------------------------------

        # The literals that every match begins with (`Literals#find`), for a
        # needle of a set of literals, if they are more than one and rule out
        # more positions than the needle `best`, or there is none; nil if
        # `best` is where the matching begins, or at no bounded distance (a
        # search finds it first, and tries no position where it is not
        # after). Nil too for literals of one byte each when the table of the
        # first bytes has few bytes: a search finds them by the bytes, faster
        # than Teddy, which takes longer for each literal that it finds.
        #
        # How many positions a set of literals at the position rules out is a
        # guess: the value of its weakest literal, less 2 bits for each bit of
        # the number of the literals that a search looks for.
        #
        #: (Needle? best) -> Array[Array[u8]]?
        def literals_of(best)
          unless best.nil?
            max = best.max
            return nil if max.nil? || max.zero?
          end

          literals = Literals.new(@ir, @byte_sets).find
          return nil if literals.nil? || literals.size < 2

          unless best.nil?
            weakest = literal_value(literals[0])
            literals.each { weakest = [weakest, literal_value(it)].min }
            penalty = 2 * log2(literals.size)
            return nil if weakest <= penalty

            order = compare_ratios(weakest - penalty, 1, value_of(best.kind, best.sets, 0, best.sets.size),
                                   spread(best.min, best.max))
            return nil if order <= 0
          end
          return nil if literals.all? { it.size == 1 } && few_first_bytes?

          literals
        end

        # The value of a literal (`value_of`).
        #
        #: (Array[u8] literal) -> u64
        def literal_value(literal)
          value = 0 #: u64
          literal.each { value += value_of_set(1 << it) }
          2 * value
        end

        # Whether the table of the first bytes of the pattern lets at most
        # `MAX_SEARCHED_BYTES` bytes through, which a search finds by `memchr`
        # or by SIMD (`prefilter_bytes` of the program).
        #
        #: () -> bool
        def few_first_bytes?
          table = head_table
          return false if table.nil?

          count = 0 #: usize
          256.times { count += 1 unless table.getbyte(it).zero? }
          count <= MAX_SEARCHED_BYTES
        end

        # The literals as a string, in their order: each a byte of its length
        # and its bytes.
        #
        #: (Array[Array[u8]] literals) -> String
        def pack_literals(literals)
          bytes = [] #: Array[u8]
          literals.sort.each do |literal|
            bytes << literal.size
            literal.each { bytes << it }
          end
          bytes.pack('C*')
        end

        # --------------------------------------------------------------------
        # The loop before the needle
        # --------------------------------------------------------------------

        # Whether every path begins with a loop of characters of one byte, each
        # in the set of the first bytes of the pattern (with the characters of
        # one byte of the same before it), right before the needle at no
        # bounded distance (see `INK_PREFILTER_LOOP_BEFORE_NEEDLE`): from the
        # position to the needle, the bytes are those of the characters that
        # the loop reads, which the table of the first bytes lets through.
        #
        #: (Needle? needle) -> bool
        def loop_before_needle?(needle)
          return false if needle.nil? || !needle.max.nil?

          after = loop_exit(@first_bytes[0] & FirstBytes::ALL_BYTES)
          after.nil? ? false : reads_first?(after, needle.sets)
        end

        # The block after the loop that every path begins with, if the
        # operations before it, those of its head, and those of its body read
        # characters of one byte of `bytes`, besides those that read nothing;
        # otherwise nil. A loop is a choice of two blocks, one of them its
        # body, which goes back to it.
        #
        #: (byte_set bytes) -> usize?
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

        # Whether the block `body` reads a character of one byte of `bytes` and
        # goes back to the block `head`.
        #
        #: (usize body, usize head, byte_set bytes) -> bool
        def loop_body?(body, head, bytes)
          ops = @ir.blocks[body].ops
          back = @ir.blocks[body].term
          return false unless back.is_a?(IR::Goto) && back.block == head && ops.all? { loop_op?(it, bytes) }

          reads = 0 #: usize
          ops.each { reads += 1 unless Prefilter.zero_width?(it) }
          reads == 1
        end

        # Whether the operation reads nothing, or a character of a set of
        # characters of one byte, each of `bytes`.
        #
        #: (IR::op op, byte_set bytes) -> bool
        def loop_op?(op, bytes)
          return true if Prefilter.zero_width?(op)
          return false unless op.is_a?(IR::CharSet)

          sets = @byte_sets.of_set(op.set)
          sets.size == 1 && bytes.allbits?(sets[0])
        end

        # Whether every path from the beginning of the block reads the bytes in
        # the sets `sets` first, each in its set in turn (past the operations
        # that read nothing and the lookarounds).
        #
        #: (usize block, Array[byte_set] sets) -> bool
        def reads_first?(block, sets)
          k = 0 #: usize
          seen = Set.new #: Set[usize]
          current = block #: usize?
          while current && !seen.include?(current)
            seen << current
            ops = @ir.blocks[current].ops
            i = 0 #: usize
            while i < ops.size
              op = ops[i]
              if op.is_a?(IR::LookBegin)
                j = Prefilter.look_end_index(ops, i, ops.size)
                return false if j.nil?

                i = j
              elsif !Prefilter.zero_width?(op)
                read, all = @byte_sets.of(op, sets.size - k)
                read.each do |set|
                  return false unless sets[k].allbits?(set)

                  k += 1
                  return true if k == sets.size
                end
                return false unless all
              end
              i += 1
            end
            current = Prefilter.next_block(@ir, @ir.blocks[current].term)
          end
          false
        end

        # --------------------------------------------------------------------
        # The first bytes
        # --------------------------------------------------------------------

        # The table of the first bytes of the pattern (see
        # `INK_PREFILTER_HEAD`), or nil if it has all of them.
        #
        #: () -> String?
        def head_table
          first = @first_bytes[0]
          return nil if first.allbits?(FirstBytes::ALL_BYTES)

          table = [] #: Array[u8]
          TreeRewrites::INK_PEEK_SIZE.times { table << (first.anybits?(1 << it) ? 1 : 0) }
          table.pack('C*')
        end

        # A needle of the byte of the table of the first bytes, if it has one
        # and not the end of the string.
        #
        #: (String? table) -> Needle?
        def single_byte(table)
          return nil if table.nil? || !table.getbyte(256).zero?

          only = [] #: Array[usize]
          256.times { only << it if table.getbyte(it) == 1 }
          only.size == 1 ? Needle.new(:literal, [1 << only[0]], 0, 0) : nil
        end

        # How common a byte is in the strings (a guess): the common ones of
        # English text, the other lowercase letters, the bytes out of ASCII,
        # the uppercase letters, the digits, the newline and the common
        # punctuation, the other printable ones, then the control characters.
        # In UTF-8, a byte that begins a character is in all the characters of
        # a script (D0 and D1 in those of Cyrillic, E4 to E9 in the CJK
        # ideographs), as common as a lowercase letter, and the bytes after it
        # are spread over 64.
        #
        #: (u8 byte) -> u8
        def rank(byte)
          COMMON.bytesize.times { |i| return 255 - i if COMMON.getbyte(i) == byte }

          utf8 = C.encoding_t(@enc)[:scheme] == C::SCHEME_UTF_8
          return utf8 ? 190 : 150 if byte >= 0xC0
          return utf8 ? 130 : 150 if byte >= 0x80
          return 200 if byte.between?(0x61, 0x7A)
          return 100 if byte.between?(0x41, 0x5A) || byte.between?(0x30, 0x39) || byte == 0x0A || byte == 0x2C || byte == 0x2E
          return 50 if byte.between?(0x21, 0x7E)

          0
        end
      end
    end
  end
end
