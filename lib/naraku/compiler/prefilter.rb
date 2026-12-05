# frozen_string_literal: true

module Naraku
  class Compiler
    # The prefilter of a program (`ink_prefilter_t`): a condition at the
    # positions from which the matching may succeed, which a search checks
    # before it tries a position. It is made from the operations that every
    # matching from the beginning of the pattern runs first, before it
    # branches or reads something other than a string (the prefix):
    #
    # - if the prefix has `\A` or `\G` before it reads anything, the matching
    #   may succeed only from that position;
    # - if it reads strings (whose bytes are then at the position, in a row),
    #   only from a position where they begin;
    # - otherwise, only from a position whose byte (or the end of the string)
    #   is in the set of the first bytes of the pattern (`FirstBytes`), if it
    #   is not all of them.
    #
    # The operations that read nothing (the assertions, the boundaries, the
    # captures, `\K`, and the lookarounds) are skipped in the prefix: they do
    # not move the position, and the matching after them reads the strings
    # after them there.
    class Prefilter
      # The operations that read nothing and move nowhere.
      ZERO_WIDTH = %i[
        assert peek word_boundary not_word_boundary grapheme_boundary not_grapheme_boundary
        capture_begin capture_end keep repeat_init atomic_begin atomic_end
      ].freeze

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
        bytes, anchor = prefix
        case anchor
        when :begin_string then return [Program::PREFILTER_BEGIN_STRING, 0, 0]
        when :begin_matching then return [Program::PREFILTER_BEGIN_MATCHING, 0, 0]
        end
        return literal(bytes) unless bytes.empty?

        first = @first_bytes[0]
        return [Program::PREFILTER_NONE, 0, 0] if first & FirstBytes::ALL_BYTES == FirstBytes::ALL_BYTES

        only = 256.times.select { first[it] == 1 }
        return literal(only[0].chr.b) if only.size == 1 && first[256].zero?

        table = Array.new(TreeRewrites::INK_PEEK_SIZE) { first[it] }.pack('C*')
        [Program::PREFILTER_BYTES, @ir.str(table), 0]
      end

      private

      # The strings that the prefix reads, joined, and the anchor (`\A` or
      # `\G`) that it has before it reads anything, or nil.
      def prefix
        bytes = +''.b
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
            when :str then bytes << @ir.strs[op[1]]
            when :set
              char = char_of(op[1])
              return [bytes, anchor] unless char

              bytes << char
            when :assert
              anchor ||= op[1] if bytes.empty? && %i[begin_string begin_matching].include?(op[1])
            when *ZERO_WIDTH then nil
            when :look_begin
              i = ((i + 1)...ops.size).find { ops[it] == [:look_end, op[1]] }
              return [bytes, anchor] unless i
            else return [bytes, anchor]
            end
            i += 1
          end
          block = next_block(@ir.blocks[block].term)
          break unless block
        end
        [bytes, anchor]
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

      # The bytes of the character of a set of one character, or nil.
      def char_of(set)
        ranges = @ir.sets[set]
        return nil unless ranges.size == 1 && ranges[0][0] == ranges[0][1]

        status, bytes = @enc.encode_with_status(ranges[0][0])
        status == :ok ? bytes : nil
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
