# frozen_string_literal: true

module Naraku
  class Compiler
    class FirstByteSets # :nodoc:
      MAX_UTF_8_CODE = 0x10FFFF #: u32
      MIN_LEAD_BYTE = 0xC2 #: u32

      # @rbs @enc: C::Encoding
      # @rbs @case_folds: CaseFolds
      # @rbs @units: bool

      #: (C::Encoding enc, CaseFolds case_folds, bool units) -> void
      def initialize(enc, case_folds, units)
        @enc = enc
        @case_folds = case_folds
        @units = units
      end

      #: (String str) -> FirstBytes::byte_set
      def str(str) = @units ? unit_bits(str) : 1 << str.getbyte(0)

      #: () -> FirstBytes::byte_set
      def any_but_newline
        @units || ascii_compatible? ? FirstBytes::ALL_BYTES ^ (1 << FirstBytes::NEWLINE) : FirstBytes::ALL_BYTES
      end

      #: (Array[u32] codes, C::charset_mode_t charset_mode, C::case_fold_t case_fold) -> FirstBytes::byte_set
      def fold_str(codes, charset_mode, case_fold)
        chars = [] #: Array[u32]
        [codes.size, C::MAX_FOLD_LEN].min.times do |i|
          @case_folds.folding_to(codes[0, i + 1], case_fold, charset_mode).each { chars << it }
        end
        set(CodeRanges.normalize(chars.uniq.map { it..it }))
      end

      # An invalid byte sequence is read as the code 0.
      #
      #: (Array[C::range] ranges) -> FirstBytes::byte_set
      def set(ranges)
        return unit_set(ranges) if @units

        utf_8 = C.encoding_t(@enc)[:scheme] == C::SCHEME_UTF_8 # rubocop:disable Naming/VariableNumber
        return FirstBytes::ALL_BYTES unless utf_8 || ascii_compatible?

        bytes = utf_8 ? utf_8_first_bytes(ranges) : ascii_first_bytes(ranges)
        invalid = ranges.any? { it.first.zero? }
        invalid ? bytes | byte_range(0x80, 0xFF) : bytes
      end

      #: (String table) -> FirstBytes::byte_set
      def self.table_bits(table)
        bits = 0 #: FirstBytes::byte_set
        table.bytesize.times { |i| bits |= 1 << i if table.getbyte(i).odd? }
        bits
      end

      private

      #: () -> bool
      def ascii_compatible? = C.scheme_info(C.encoding_t(@enc)[:scheme])[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE)

      #: (Array[C::range] ranges) -> FirstBytes::byte_set
      def utf_8_first_bytes(ranges)
        bits = 0 #: FirstBytes::byte_set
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
      #: (u32 low, u32 high) -> FirstBytes::byte_set
      def lead_run(low, high)
        return byte_range(low, high) if high <= 0x7F || low >= MIN_LEAD_BYTE

        byte_range(low, 0x7F) | byte_range(MIN_LEAD_BYTE, high)
      end

      # Any character out of ASCII begins with a byte out of it.
      #
      #: (Array[C::range] ranges) -> FirstBytes::byte_set
      def ascii_first_bytes(ranges)
        bits = 0 #: FirstBytes::byte_set
        ranges.each { |range| bits |= byte_range(range.first, [range.last, 0x7F].min) if range.first <= 0x7F }
        ranges.any? { it.last > 0x7F } ? bits | byte_range(0x80, 0xFF) : bits
      end

      # Any unit that is not a character is from 0xD800.
      #
      #: (Array[C::range] ranges) -> FirstBytes::byte_set
      def unit_set(ranges)
        bits = 0 #: FirstBytes::byte_set
        ranges.each { |range| bits |= byte_range([range.first, 0xFF].min, [range.last, 0xFF].min) }
        ranges.any? { it.first.zero? } ? bits | (1 << 0xFF) : bits
      end

      #: (String str) -> FirstBytes::byte_set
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
        return FirstBytes::ALL_BYTES if str.bytesize < size

        code = 0 #: u32
        size.times { |i| code = (code * 256) + str.getbyte(big ? i : size - 1 - i) }
        1 << [code, 0xFF].min
      end

      #: (u32 first, u32 last) -> FirstBytes::byte_set
      def byte_range(first, last) = (FirstBytes::ALL_BYTES >> (255 - last)) ^ (FirstBytes::ALL_BYTES >> (256 - first))
    end
  end
end
