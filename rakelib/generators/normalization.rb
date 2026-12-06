# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/unicode/normalization'
require_relative '../../tools/lib/unicode/trie'

module Generators
  # The generator of the tables of the Unicode normalization forms
  # (src/encoding/normalize.c):
  #
  # - The information of each code point (a three-stage table): its canonical
  #   combining class and its quick check values (NFD_QC, NFKD_QC, NFC_QC,
  #   NFKC_QC).
  # - The record of each code point with a decomposition or that is the first
  #   character of a primary composite (a three-stage table of the offsets of
  #   the records): its full canonical and compatibility decompositions, and
  #   the primary composites that start with it.
  #
  # The Hangul syllables are decomposed and composed by the formulas of the
  # Unicode Standard (3.12), and are not in the records.
  class NormalizationTables
    NOTICE = GeneratedFiles.notice(__FILE__)

    INFO_BITS = {
      nfd: { no: 1 << 8 },
      nfkd: { no: 1 << 9 },
      nfc: { no: 1 << 10, maybe: 1 << 11 },
      nfkc: { no: 1 << 12, maybe: 1 << 13 },
    }.freeze

    # The bytes of a code point in the schemes of Unicode codes, by the kind of the
    # scheme (the UTF-8 kind is also WTF-8, and the UTF-16 kind also WTF-16).
    SCHEME_KINDS = {
      'UTF_8' => ->(u) { [0x80, 0x800, 0x10000, 0x110000].index { u < it } + 1 },
      'CESU_8' => ->(u) { [0x80, 0x800, 0x10000].index { u < it }&.+(1) || 6 },
      'UTF_16' => ->(u) { u < 0x10000 ? 2 : 4 },
      'UTF_32' => ->(_) { 4 },
    }.freeze

    def self.generate(out, version) = new(version).write(out)

    def initialize(version)
      @version = version
      @norm = Unicode::Normalization.shared(version)
      build_info
      build_records
      build_factors
    end

    # The information of each code point.
    def build_info
      @info = Hash.new(0)
      @norm.ccc.each { |code, ccc| @info[code] |= ccc }
      @norm.quick_checks.each do |form, values|
        values.each { |code, value| @info[code] |= INFO_BITS.fetch(form).fetch(value) }
      end

      # The first code point that is not a starter with the quick check Yes, by form:
      # the code points below it are passed through without the table.
      @stable_below = Unicode::Normalization::FORMS.keys.to_h do |form|
        mask = INFO_BITS.fetch(form).values.sum | 0xFF
        [form, @info.select { |_, v| v.anybits?(mask) }.keys.min]
      end
    end

    # A code point as 16-bit units: itself, or a pair of surrogates for a code
    # point out of the BMP (no decomposition has a surrogate code point).
    def to_units(code)
      return [code] if code < 0x10000

      raise 'a surrogate in a decomposition' if (0xD800..0xDFFF).cover?(code)

      [0xD800 + ((code - 0x10000) >> 10), 0xDC00 + ((code - 0x10000) & 0x3FF)]
    end

    # The records. The canonical decompositions have at most 7 code points, the
    # compatibility ones at most 31, and a first character starts at most 255
    # composites (the bits of the header of a record).
    def build_records
      compositions = @norm.compositions.sort.map { |first, seconds| [first, seconds.sort] }
      composition_offsets = {}
      @composition_values = []
      compositions.each do |first, seconds|
        composition_offsets[first] = @composition_values.size / 2
        seconds.each { |second, composite| @composition_values.push(second, composite) }
      end

      record_codes = (@norm.decomposable_codes + compositions.map(&:first)).uniq.sort
      @data = [0] # the offset 0 is no record
      @record_of = {}
      @max_canonical = 0
      @max_compat = 0
      record_codes.each do |code|
        canonical = @norm.canonical(code)
        compat = @norm.compat(code)
        canonical = [] if canonical == [code]
        compat = [] if compat == [code] || compat == canonical
        @max_canonical = [@max_canonical, canonical.size].max
        @max_compat = [@max_compat, compat.size, canonical.size].max
        seconds = @norm.compositions.fetch(code, {})
        raise 'a decomposition too long for a record' if canonical.size > 7 || compat.size > 31
        raise 'too many composites for a record' if seconds.size > 255
        raise 'too many composites' if composition_offsets.fetch(code, 0) > 0xFFFF

        @record_of[code] = @data.size
        @data.push(canonical.size | (compat.size << 3) | (seconds.size << 8), composition_offsets.fetch(code, 0))
        @data.concat((canonical + compat).flat_map { to_units(it) })
      end
      raise 'too many records for the table of the offsets' if @data.size > 0xFFFF
    end

    # The bounds of the expansion.
    def build_factors
      # The composition does not lengthen a text: a primary composite is not longer
      # than its two characters in any scheme, so that the decomposition gives the
      # bound of the composed forms too.
      SCHEME_KINDS.each do |kind, bytes|
        @norm.compositions.each do |first, seconds|
          seconds.each do |second, composite|
            next if bytes.call(composite) <= bytes.call(first) + bytes.call(second)

            raise format('U+%04X is longer than U+%04X U+%04X in %s', composite, first, second, kind)
          end
        end
      end

      decomposed_codes = @norm.decomposable_codes + Unicode::Normalization::HANGUL_SYLLABLES.to_a
      @factors = SCHEME_KINDS.to_h do |kind, bytes|
        values = %i[canonical compat].to_h do |kind_of_decomposition|
          factor = decomposed_codes.map do |code|
            d = @norm.decomposition(code, compat: kind_of_decomposition == :compat)
            (d.sum { bytes.call(it) } + bytes.call(code) - 1) / bytes.call(code)
          end.max
          [kind_of_decomposition, [factor, 1].max]
        end
        [kind, values]
      end
    end

    def hex(code) = format('0x%04X', code)

    def write(out)
      write_definitions(out)
      write_tables(out)
    end

    def write_definitions(out)
      out.puts "// #{NOTICE}"
      out.puts "// The Unicode normalization forms of Unicode #{@version}, from the files of the UCD"
      out.puts '// (SHA-256):'
      @norm.digests.each { |file, digest| out.puts "//   #{file} #{digest}" }
      out.puts
      out.puts '// The information of a code point (`normalization_info`): its canonical'
      out.puts '// combining class, and its quick check values other than Yes.'
      out.puts 'enum {'
      out.puts '  NORMALIZATION_CCC_MASK = 0xFF,'
      INFO_BITS.each do |form, values|
        values.each { |value, bit| out.puts "  NORMALIZATION_#{form.upcase}_#{value.upcase} = 0x#{bit.to_s(16).upcase}," }
      end
      out.puts '};'
      out.puts
      out.puts '// The code points below these are starters with the quick check Yes in each form.'
      @stable_below.each { |form, code| out.puts "#define NORMALIZATION_#{form.upcase}_STABLE_BELOW #{hex(code)}" }
      out.puts
      out.puts '// The longest full decompositions (in code points).'
      out.puts "#define NORMALIZATION_MAX_CANONICAL_LEN #{@max_canonical}"
      out.puts "#define NORMALIZATION_MAX_COMPAT_LEN #{@max_compat}"
      out.puts
      out.puts '// The largest number of the bytes of the full decomposition of a character per'
      out.puts '// byte of the character, in the schemes of Unicode codes (canonical and'
      out.puts '// compatibility): the bounds of the expansion of the normalization.'
      @factors.each do |kind, values|
        values.each { |k, factor| out.puts "#define NORMALIZATION_#{kind}_#{k.upcase}_FACTOR #{factor}" }
      end
      out.puts
    end

    def write_tables(out)
      out.puts '// The records: NORMALIZATION_DATA[offset] and NORMALIZATION_DATA[offset + 1]'
      out.puts '// are the header of a record (`normalization_record` gives the offset of a'
      out.puts '// code point, 0 for none), and the code points of its decompositions follow'
      out.puts '// it as 16-bit units (a code point out of the BMP as a pair of surrogates).'
      out.puts '// The first word of the header has the length of the full canonical'
      out.puts '// decomposition (bits 0..2), the length of the full compatibility'
      out.puts '// decomposition when it differs from the canonical one (bits 3..7; 0 when it'
      out.puts '// is the same), and the number of the primary composites that start with the'
      out.puts '// code point (bits 8..15); the second word is the index of the first of them'
      out.puts '// in NORMALIZATION_COMPOSITIONS. The lengths are in code points, and a code'
      out.puts '// point without a canonical decomposition has the length 0.'
      out.puts "static const uint16_t NORMALIZATION_DATA[#{@data.size}] = {"
      @data.each_slice(12) { |slice| out.puts "  #{slice.map { format('0x%X', it) }.join(', ')}," }
      out.puts '};'
      out.puts
      out.puts '// The primary composites: the pairs `second, composite` of each first'
      out.puts '// character, sorted by the second character.'
      out.puts "static const uint32_t NORMALIZATION_COMPOSITIONS[#{@composition_values.size}] = {"
      @composition_values.each_slice(8) { |slice| out.puts "  #{slice.map { hex(it) }.join(', ')}," }
      out.puts '};'
      out.puts

      info_trie = Unicode::Trie.new(@info)
      warn "normalization info trie: #{info_trie.size} bytes (b2=#{info_trie.b2}, b3=#{info_trie.b3})"
      out.puts '// The information of each code point.'
      info_trie.emit(out, 'NORMALIZATION_INFO', 'normalization_info')
      out.puts

      record_trie = Unicode::Trie.new(@record_of)
      warn "normalization record trie: #{record_trie.size} bytes (b2=#{record_trie.b2}, b3=#{record_trie.b3})"
      warn "normalization data: #{@data.size * 2} bytes, compositions: #{@composition_values.size * 4} bytes"
      out.puts '// The offset of the record of each code point (0 for none).'
      record_trie.emit(out, 'NORMALIZATION_RECORD', 'normalization_record')
    end
  end
end
