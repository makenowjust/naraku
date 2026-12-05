# frozen_string_literal: true

module Naraku
  class Compiler
    # The prefilter of a program (`ink_prefilter_t`): a condition at the
    # positions from which the matching may succeed, which a search checks
    # before it tries a position. It is made from the operations that every
    # matching from the beginning of the pattern runs first, before it
    # branches or reads a character of a length that the pattern does not
    # tell (the prefix):
    #
    # - if the prefix has `\A` or `\G` before it reads anything, the matching
    #   may succeed only from that position;
    # - if it reads characters of known bytes (strings, and characters of
    #   sets of one character), only from a position where their bytes begin;
    # - if it reads characters of known lengths (also of sets of characters
    #   of one byte, and strings under `i` whose characters fold from
    #   characters of the same length alone), only from a position where the
    #   bytes in a row are in the sets of the bytes that they may read (the
    #   bytes that it reads first, if they are two or more);
    # - otherwise, only from a position whose byte (or the end of the string)
    #   is in the set of the first bytes of the pattern (`FirstBytes`), if it
    #   is not all of them.
    #
    # The operations that read nothing (the assertions, the boundaries, the
    # captures, `\K`, and the lookarounds) are skipped in the prefix: they do
    # not move the position, and the matching after them reads the
    # characters after them there.
    class Prefilter
      # The operations that read nothing and move nowhere.
      ZERO_WIDTH = %i[
        assert peek word_boundary not_word_boundary grapheme_boundary not_grapheme_boundary
        capture_begin capture_end keep repeat_init atomic_begin atomic_end
      ].freeze

      # The most sets of the bytes of a prefilter (the first ones of the
      # prefix are a condition too).
      MAX_SETS = 32

      # The bytes from the most common in the strings to the less common: the
      # space and the letters of English text by their frequency. The other
      # bytes are ranked by `rank`.
      COMMON = ' etaoinshrdlcumwfgypbvkjxqz'.b.freeze

      def initialize(ir, enc, first_bytes)
        @ir = ir
        @enc = enc
        @first_bytes = first_bytes
      end

      # The prefilter: `[kind, str, offset]` (see `ink_prefilter_t`).
      def to_a
        sets, anchor = prefix
        case anchor
        when :begin_string then return [Program::PREFILTER_BEGIN_STRING, 0, 0]
        when :begin_matching then return [Program::PREFILTER_BEGIN_MATCHING, 0, 0]
        end
        bytes = sets.take_while { single?(it) }.map { it.bit_length - 1 }.pack('C*')
        return literal(bytes) if bytes.bytesize >= 2 || (!bytes.empty? && bytes.bytesize == sets.size)
        return [Program::PREFILTER_SETS, @ir.str(pack_sets(sets.take(MAX_SETS))), 0] if sets.size >= 2

        first_bytes
      end

      private

      # The sets of the bytes (as the bits of integers) that the prefix reads
      # at the positions from where it begins, in turn, and the anchor (`\A`
      # or `\G`) that it has before it reads anything, or nil.
      def prefix
        sets = []
        anchor = nil
        block = 0
        visited = {}
        until visited[block]
          visited[block] = true
          ops = @ir.blocks[block].ops
          i = 0
          while i < ops.size
            op = ops[i]
            case op[0]
            when :str then @ir.strs[op[1]].each_byte { sets << (1 << it) }
            when :set
              read = sets_of_set(op[1])
              return [sets, anchor] unless read

              sets.concat(read)
            when :str_fold
              read, all = fold_sets(op[1], op[2])
              sets.concat(read)
              return [sets, anchor] unless all
            when :assert
              anchor ||= op[1] if sets.empty? && %i[begin_string begin_matching].include?(op[1])
            when *ZERO_WIDTH then nil
            when :look_begin
              i = ((i + 1)...ops.size).find { ops[it] == [:look_end, op[1]] }
              return [sets, anchor] unless i
            else return [sets, anchor]
            end
            i += 1
          end
          block = next_block(@ir.blocks[block].term)
          break unless block
        end
        [sets, anchor]
      end

      # The block where the prefix goes on after a terminator, or nil: after
      # a move, the first iteration of a repetition that has one, or after a
      # negative lookaround (where the matching goes on at the position).
      def next_block(term)
        case term[0]
        when :goto then term[1]
        when :repeat then @ir.repeats[term[1]][0].positive? ? term[3] : nil
        when :neg_look then term[3]
        end
      end

      # The sets of the bytes of a character of the set `set`, or nil: the
      # bytes of the character of a set of one, or the bytes of a set of
      # characters of one byte. The code 0 is out of them, as an invalid byte
      # sequence is read as it.
      def sets_of_set(set)
        ranges = @ir.sets[set]
        return nil if ranges.empty? || ranges[0][0].zero?

        if ranges.size == 1 && ranges[0][0] == ranges[0][1]
          bytes = encode(ranges[0][0])
          return bytes&.bytes&.map { 1 << it }
        end
        return nil unless @enc.ascii_compatible? && ranges[-1][1] <= 0x7F

        [ranges.sum { |first, last| ((1 << (last - first + 1)) - 1) << first }]
      end

      # The sets of the bytes of the characters that the string after the case
      # folding `fold_str` by the case folding `fold` (of the IR) reads, while
      # the characters that fold to each of its codes are of the same length,
      # and none folds to codes from it on, more than one; and whether they
      # are those of all the codes.
      def fold_sets(fold_str, fold)
        sets = []
        codes = @ir.fold_strs[fold_str]
        mode, *case_fold = @ir.folds[fold]
        case_fold = CaseFold.from_ext(*case_fold)
        mode = Encoding::MODES.key(mode)
        codes.each_index do |i|
          encoded = fold_variants(codes, i, case_fold, mode)
          return [sets, false] unless encoded

          encoded[0].bytesize.times { |j| sets << encoded.sum { 1 << it.getbyte(j) } }
        end
        [sets, true]
      end

      # The bytes of the characters that fold to the code `i` of `codes`, if
      # they are of the same length and none folds to its codes from it on,
      # more than one; otherwise nil.
      def fold_variants(codes, i, case_fold, mode)
        code = codes[i]
        return nil if code.zero?

        others = @enc.unfold(codes[i, Encoding::MAX_FOLD_LEN], case_fold, mode:)
        return nil if others.any? { |n, _| n > 1 }

        chars = others.map { it[1] }
        chars << code if @enc.fold(code, case_fold, mode:) == [code]
        encoded = chars.map { encode(it) }
        encoded.empty? || encoded.any?(nil) || encoded.map(&:bytesize).uniq.size != 1 ? nil : encoded
      end

      def encode(code)
        status, bytes = @enc.encode_with_status(code)
        status == :ok ? bytes : nil
      end

      def single?(set) = set.nobits?(set - 1)

      # The sets as a string: 32 bytes each, the bit `b % 8` of the byte `b /
      # 8` for the byte `b`.
      def pack_sets(sets) = sets.flat_map { |set| Array.new(32) { (set >> (8 * it)) & 0xFF } }.pack('C*')

      # The prefilter by the first bytes of the pattern.
      def first_bytes
        first = @first_bytes[0]
        return [Program::PREFILTER_NONE, 0, 0] if first & FirstBytes::ALL_BYTES == FirstBytes::ALL_BYTES

        only = 256.times.select { first[it] == 1 }
        return literal(only[0].chr.b) if only.size == 1 && first[256].zero?

        table = Array.new(TreeRewrites::INK_PEEK_SIZE) { first[it] }.pack('C*')
        [Program::PREFILTER_BYTES, @ir.str(table), 0]
      end

      # A literal prefilter, which looks for the least common byte of `bytes`
      # first.
      def literal(bytes)
        offset = (0...bytes.bytesize).min_by { [rank(bytes.getbyte(it)), it] }
        [Program::PREFILTER_LITERAL, @ir.str(bytes), offset]
      end

      # How common a byte is in the strings (a guess): the common ones of
      # English text, the other lowercase letters, the bytes out of ASCII, the
      # uppercase letters, the digits, the newline and the common punctuation,
      # the other printable ones, then the control characters.
      def rank(byte)
        common = COMMON.index(byte.chr)
        return 255 - common if common

        case byte
        when 0x61..0x7A then 200
        when 0x80..0xFF then 150
        when 0x41..0x5A, 0x30..0x39, 0x0A, 0x2C, 0x2E then 100
        when 0x21..0x7E then 50
        else 0
        end
      end
    end
  end
end
