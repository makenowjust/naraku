# frozen_string_literal: true

require_relative '../generated_files'
require_relative 'charsets'
require_relative '../../tools/lib/compat_rules'
require_relative '../../tools/lib/encodings'
require_relative '../../tools/lib/unicode/normalization'
require_relative '../../tools/lib/unicode/string_props'

module Generators
  # The generator of the tables of the consistent charset of a non-Unicode
  # encoding. The sets of the properties of characters are not in the tables:
  # they are derived at run time from the table and the Unicode properties, and
  # cached by the host.
  class ConsistentCharset
    NOTICE = GeneratedFiles.notice(__FILE__)

    # The user-defined areas (Co), and the character sets that only Emacs
    # defines in Emacs-Mule. The user-defined area of Windows-31J is mapped to
    # the private use area.
    USER_DEFINED_AREAS = {
      'shift_jis' => [0xF040..0xF9FC],
      'euc_jp' => [0xF5A1..0xFEFE, 0x8FF5A1..0x8FFEFE],
      # KS X 1001 reserves the rows 41 and 94 for user-defined characters; CP949 does not map them.
      'euc_kr' => [0xC9A1..0xC9FE, 0xFEA1..0xFEFE],
      'cp949' => [0xC9A1..0xC9FE, 0xFEA1..0xFEFE],
      # GB2312: the rows 10..15 and 88..94, the user-defined areas 1 and 2 of GBK and GB 18030.
      'gb2312' => [0xAAA1..0xAFFE, 0xF8A1..0xFEFE],
      # GB12345: the same, without its rows 88 and 89 (which have characters).
      'gb12345' => [0xAAA1..0xAFFE, 0xFAA1..0xFEFE],
      # GBK: the user-defined areas 1 and 2 with the second bytes A1..FE, and 3
      # with the second bytes 40..A0.
      'gbk' => [*[*0xAA..0xAF, *0xF8..0xFE].map { ((it << 8) | 0xA1)..((it << 8) | 0xFE) },
                *(0xA1..0xA7).map { ((it << 8) | 0x40)..((it << 8) | 0xA0) }],
      'big5' => [0xFA40..0xFEFE],
      'emacs_mule' => CompatRules.emacs_mule_private_use,
      'stateless_iso_2022_jp_kddi' => CompatRules::STATELESS_KDDI_EMOJI_ROWS,
    }.freeze

    # The code points as themselves: a character may have a code both in the
    # table and in the linear ranges.
    UNICODE_LINEAR_FORM = 'INK_CHARSET_LINEAR_UNICODE'

    # The sets of properties given directly to codes not in Unicode yet: those
    # of a character of Unicode, without the ones of the code point itself.
    DIRECT_PROPS_SETS = {
      # An ideograph: Lo, Han, Ideographic (as U+4E00).
      'han-ideograph' => 0x4E00,
      # A radical or a component of ideographs: So, Han (as the Kangxi radical U+2F00).
      'han-component' => 0x2F00,
    }.freeze
    DIRECT_PROPS_EXCLUDED = /\A(BLOCK_|AGE_|UNIFIED_IDEOGRAPH\z|RADICAL\z)/

    # Apple's transcoding hints are not characters of the text.
    APPLE_TRANSCODING_HINTS = 0xF860..0xF87F

    def self.generate(out, version, name, symbol, scheme) = new(version, name, symbol, scheme).write(out)

    # As `linear_code` of src/encoding/charset/mapped.c.
    def self.linear_code(form, index)
      return index if form == UNICODE_LINEAR_FORM
      raise "unknown form of linear ranges: #{form}" unless form == 'INK_CHARSET_LINEAR_GB18030_FOUR_BYTE'

      ((((index / 12_600) + 0x81) << 24) | ((((index / 1260) % 10) + 0x30) << 16) | ((((index / 10) % 126) + 0x81) << 8) |
       ((index % 10) + 0x30))
    end

    # The index of a code of the four-byte area of GB18030 (as `linear_code`, reversed).
    def self.linear_index(code)
      bytes = [code >> 24, (code >> 16) & 0xFF, (code >> 8) & 0xFF, code & 0xFF]
      return nil unless bytes[0].between?(0x81, 0xFE) && bytes[1].between?(0x30, 0x39) &&
                        bytes[2].between?(0x81, 0xFE) && bytes[3].between?(0x30, 0x39)

      ((((bytes[0] - 0x81) * 10) + bytes[1] - 0x30) * 1260) + ((bytes[2] - 0x81) * 10) + bytes[3] - 0x30
    end

    def self.ranges_of(codes)
      codes.slice_when { |a, b| b != a + 1 }.map { [it.first, it.last] }
    end

    def initialize(version, name, symbol, scheme)
      @version = version
      @name = name
      @symbol = symbol
      @scheme = scheme
      @cs = CompatRules.charset(name)
      @case_map = Unicode::CaseMap.shared(version)
      @unicode_form = @cs.linear && @cs.linear[:form] == UNICODE_LINEAR_FORM
      @prefix = symbol.delete_prefix('ink_').upcase
      build_folds
      check_linear_ranges
      check_cases
    end

    def catalog = Unicode::CharPropCatalog.shared(@version)

    def linear_code(form, index) = self.class.linear_code(form, index)

    def ranges_of(codes) = self.class.ranges_of(codes)

    def hex(code) = Charsets.hex(code)

    def to_initializer(to) = Charsets.to_initializer(to)

    # The case folding restricted to the characters of the charset.
    def build_folds
      cs = @cs
      case_map = @case_map
      # Codes mapped to the same character: the reverse table maps the character
      # to the smallest code, and the case folding keeps each uncased one alone.
      code_of = @code_of = {}
      cs.unicode.sort.each { |code, u| code_of[u] ||= code }
      folds = []
      # `code_of` also finds the characters of the linear ranges, and the
      # characters of the ranges that fold have their foldings.
      if cs.linear
        linear_code_of = @linear_code_of = lambda do |u|
          first, _, base = cs.linear[:ranges].find { |a, b, v| u >= v && u - v <= b - a }
          index = first ? first + u - base : cs.linear.fetch(:exceptions, {}).key(u)
          index && linear_code(cs.linear[:form], index)
        end
        code_of.default_proc = proc { |_, u| linear_code_of.call(u) }
        # With the code points as themselves, a folding goes to the code point.
        code_of.clear if @unicode_form
        # With the code points as themselves, the codes of the linear ranges fold
        # as in Unicode at run time.
        unless @unicode_form
          explicit = cs.unicode.values.to_set
          @linear_unicode = case_map.fold_items.keys.filter_map do |u|
            code = linear_code_of.call(u) unless explicit.include?(u)
            code && [code, u]
          end.to_h
          linear_cs = CompatRules::Charset.new(name: cs.name, encoding: cs.encoding, codes: @linear_unicode.keys.sort,
                                               unicode: @linear_unicode, place: {})
          folds += CompatRules.build_folds(linear_cs, case_map, code_of)
        end
      end
      folds += CompatRules.build_folds(cs, case_map, code_of)
      # The codes of one cased character are in one class: a code other than the
      # smallest one folds to it when its character folds to itself. The
      # duplicated codes of a kanji do not match each other under `/i`.
      cs.unicode.group_by { |_, u| u }.each do |u, entries|
        codes = entries.map(&:first)
        codes << linear_code_of.call(u) if @unicode_form && linear_code_of.call(u)
        next if codes.size < 2

        cased = %i[lower upper title].any? { case_map.case_map(it, [u]) != [u] } || case_map.fold([u], mode: :full) != [u]
        next unless cased

        codes.sort.each do |code|
          next if code == code_of[u] || folds.any? { it.code == code }

          folds << CompatRules::Fold.new(code:, to: [code_of[u]], full_only: false)
        end
      end
      # The case of a code mapped to a sequence is the case of the sequence,
      # character by character, if the charset has a code of the result. As for a
      # character, the codes of one cased sequence are one class.
      code_of_sequence = @code_of_sequence = cs.sequences.sort.group_by(&:last).transform_values { it.first.first }
      cs.sequences.sort.each do |code, seq|
        targets = %i[simple full].map do |mode|
          folded = seq.flat_map { case_map.fold([it], mode:) }
          cased = folded != seq || %i[lower upper title].any? { |type| seq.any? { case_map.case_map(type, [it]) != [it] } }
          cased ? code_of_sequence[folded] : nil
        end
        simple, full = targets
        folds << CompatRules::Fold.new(code:, to: [simple], full_only: false) if simple && simple != code
        folds << CompatRules::Fold.new(code:, to: [full], full_only: true) if full && full != code && full != simple
      end
      @folds = folds.sort_by { |fold| [fold.code, fold.full_only ? 1 : 0] }
      @unfolds = @folds.sort_by { |fold| [fold.to.size, *fold.to, fold.code] }
      raise 'too long folding' if @folds.any? { it.to.size > 3 }
    end

    def check_linear_ranges
      @linear_unicode_of = lambda do |code|
        first, _, base = @cs.linear[:ranges].find { |a, b, _| code.between?(a, b) } if @unicode_form
        first && (base + code - first)
      end
      # With the code points as themselves, a code of the linear ranges folds as
      # Unicode at run time, so the codes of the table must have no case in
      # Unicode as code points, and fold only to codes of the ranges.
      return unless @unicode_form

      cased_as_code_points = %w[UPPER LOWER].map { |name| catalog.char_props.find { it.constant_name == name } }
      (@cs.unicode.keys | @cs.sequences.keys).each do |code|
        raise format('U+%04X is out of the linear ranges and in the ranges', code) if @linear_unicode_of.call(code)

        folds_itself = %i[simple full].all? { @case_map.fold([code], mode: it) == [code] }
        if !folds_itself || cased_as_code_points.any? { it.range_set.include?(code) }
          raise format('U+%04X is out of the linear ranges and has a case in Unicode', code)
        end
      end
      @folds.each do |fold|
        raise format('U+%04X folds to a code out of the linear ranges', fold.code) unless fold.to.all? { @linear_unicode_of.call(it) == it }
      end
    end

    def check_cases
      cs = @cs
      case_map = @case_map
      user_defined = USER_DEFINED_AREAS.fetch(@name, []).flat_map(&:to_a).to_set
      @valid = cs.codes
      @private_use = @valid.select do |code|
        user_defined.include?(code) && !cs.unicode.key?(code) && !cs.sequences.key?(code) && !cs.direct_props.key?(code)
      end
      raise 'a code with direct properties has a mapping' if cs.direct_props.any? { |code, _| cs.unicode.key?(code) }

      # The case mapping of a mapped charset goes through Unicode, and a code
      # without a Unicode character stays as it is: that is right only because
      # such a code has no case in either mode.
      case_props = %w[UPPER LOWER CASED CHANGES_WHEN_CASEMAPPED GENERAL_CATEGORY_CASED_LETTER].map do |prop_name|
        catalog.char_props.find { it.constant_name == prop_name } or raise "no property #{prop_name}"
      end
      DIRECT_PROPS_SETS.each do |set, like|
        cased = case_props.any? { it.range_set.include?(like) } ||
                %i[lower upper title].any? { case_map.case_map(it, [like]) != [like] } ||
                %i[simple full].any? { case_map.fold([like], mode: it) != [like] }
        raise "the properties given directly (#{set}) have a case" if cased
      end
      mapped = lambda do |code|
        next true if cs.unicode.key?(code) || cs.sequences.key?(code)
        next false unless cs.linear
        next !@linear_unicode_of.call(code).nil? if @unicode_form

        index = self.class.linear_index(code)
        !index.nil? && (cs.linear[:ranges].any? { |a, b, _| index.between?(a, b) } || cs.linear.fetch(:exceptions, {}).key?(index))
      end
      consistent_name = @symbol.delete_prefix('ink_charset_')
      ENCODINGS.values.select { it[3] == consistent_name }.map { it[2] }.uniq.each do |compat|
        # A Unicode compat charset: the codes of the table out of the linear ranges
        # have no case in Unicode (checked above), and the others map to themselves.
        next if compat.start_with?('unicode') || compat == consistent_name

        compat_name, = COMPAT_CHARSETS.find { |_, (compat_symbol, _)| compat_symbol == "ink_charset_#{compat}" }
        raise "no compat charset #{compat}" unless compat_name

        table, case_map_table = CompatRules.build(compat_name, @version)
        cased = table.props.select { %w[UPPER LOWER].include?(it.constant_name) }.flat_map { it.ranges.flat_map { |a, b| [*a..b] } }
        cased += table.folds.flat_map { [it.code, *it.to] }
        cased += case_map_table.maps.reject { it.to == [it.code] }.flat_map { [it.code, *it.to] }
        unmapped = cased.uniq.sort.reject { mapped.call(it) }
        next if unmapped.empty?

        raise "codes with case in #{compat} have no Unicode character: #{unmapped.first(8).map { format('0x%X', it) }.join(' ')}"
      end
    end

    def write(out)
      out.puts "// #{NOTICE}"
      out.puts "// The consistent charset for #{@cs.encoding} (Unicode #{@version})."
      if @unicode_form
        out.puts '// The codes of the linear ranges are the code points as themselves; the'
        out.puts '// tables have only the codes out of them.'
      end
      out.puts
      out.puts '#include <naraku/internal/charset.h>'
      out.puts

      write_mapping(out)
      write_reverse_mapping(out)
      write_sequences(out)
      write_valid(out)
      write_direct_props(out)
      write_folds(out)
      write_constant_start(out)
      write_string_props(out)
      write_charset(out)
    end

    # The table from codes to Unicode, by rows of 256 codes. A code mapped to a
    # sequence has the properties of its base character, the first that is not
    # one of Apple's transcoding hints.
    def write_mapping(out)
      @forward = @cs.unicode.merge(@cs.sequences.transform_values { |seq| seq.find { !APPLE_TRANSCODING_HINTS.cover?(it) } })
      rows = @forward.keys.group_by { it >> 8 }.sort
      values = []
      @row_entries = []
      @exceptions = []
      rows.each do |row, codes|
        first = codes.map { it & 0xFF }.min
        last = codes.map { it & 0xFF }.max
        @row_entries << [row, first, last - first + 1, values.size]
        (first..last).each do |b|
          u = @forward[(row << 8) | b]
          if u.nil?
            values << 0
          elsif u > 0xFFFE
            values << 0xFFFF
            @exceptions << [(row << 8) | b, u]
          else
            raise 'U+0000 is only for the code 0' if u.zero? && ((row << 8) | b) != 0

            values << u
          end
        end
      end
      out.puts "static const ink_charset_mapping_row_t #{@prefix}_MAPPING_ROWS[] = {"
      @row_entries.each_slice(4) { |slice| out.puts "  #{slice.map { |r, f, c, o| "{#{hex(r)}, #{hex(f)}, #{c}, #{o}}," }.join(' ')}" }
      out.puts '};'
      out.puts
      out.puts "static const uint16_t #{@prefix}_MAPPING_VALUES[] = {"
      values.each_slice(12) { |slice| out.puts "  #{slice.map { hex(it) }.join(', ')}," }
      out.puts '};'
      out.puts
      out.puts "static const ink_charset_mapping_t #{@prefix}_MAPPING_EXCEPTIONS[] = {"
      @exceptions.each { |code, u| out.puts "  {#{hex(code)}, #{hex(u)}}," }
      out.puts '  {0, 0},' if @exceptions.empty?
      out.puts '};'
      out.puts
    end

    # The reverse table needs only the characters that a case mapping or the
    # Unicode normalization can give.
    def reverse_targets
      case_map = @case_map
      targets = Set.new
      case_map.mappable_codes.each do |u|
        outputs = %i[lower upper title].flat_map do |type|
          [case_map.case_map(type, [u]), case_map.case_map(type, [u], language: :turkic)]
        end
        outputs += [case_map.fold([u], mode: :full), case_map.fold([u], mode: :simple),
                    case_map.fold([u], mode: :full, language: :turkic)]
        outputs.each { |out| out.each { targets << it } unless out == [u] }
      end
      # The characters of the conditional mappings of SpecialCasing.txt (Final_Sigma and the language rules).
      [0x03C2, 0x0069, 0x0307, 0x0300, 0x0301, 0x0303, 0x012F, 0x006A, 0x0131, 0x0130].each { targets << it }
      # With the linear ranges, which cover every character of Unicode, the
      # normalization can give the decompositions and composites of all.
      normalization = Unicode::Normalization.shared(@version)
      sequence_chars = @cs.sequences.values.flatten.reject { APPLE_TRANSCODING_HINTS.cover?(it) }
      charset_chars =
        if @cs.linear
          hangul = [*Unicode::Normalization::HANGUL_L, *Unicode::Normalization::HANGUL_V, *Unicode::Normalization::HANGUL_T]
          normalization.decomposable_codes + normalization.compositions.keys +
            normalization.compositions.values.flat_map(&:keys) + hangul
        else
          @cs.unicode.values + sequence_chars
        end
      targets.merge(normalization.reachable_characters(charset_chars))
      targets.merge(sequence_chars)
      # The bound of `nk_encoding_normalize_bound` for UTF-8 must hold for the
      # codes of the table too.
      if @unicode_form
        @cs.unicode.transform_values { [it] }.merge(@cs.sequences).each do |code, chars|
          bytes = %i[nfd nfkd].map { |form| normalization.normalize(chars, form).sum { [it].pack('U').bytesize } }.max
          raise format('U+%04X normalizes to %d bytes', code, bytes) if bytes > 3 * [code].pack('U').bytesize
        end
      end
      targets
    end

    # The reverse table, and the slots.
    def write_reverse_mapping(out)
      targets = reverse_targets
      # A character of several codes has an entry per slot, in the order that
      # encoding chooses; the case mapping takes the entry in the slot of the
      # original code.
      slot_of = ->(code) { @cs.slots.index { |_, ranges| ranges.any? { it.cover?(code) } } }
      # With the code points as themselves, a character of the table has its own
      # code point too.
      @reverse = @cs.unicode.select { |_, u| targets.include?(u) }.group_by(&:last).sort.flat_map do |u, entries|
        entries += [[@linear_code_of.call(u), u]] if @unicode_form && @linear_code_of.call(u)
        entries.map(&:first).sort_by { [slot_of.call(it) || -1, it] }.uniq { slot_of.call(it) }.map { [it, u] }
      end
      out.puts "static const ink_charset_mapping_t #{@prefix}_REVERSE_MAPPINGS[] = {"
      @reverse.each_slice(4) { |slice| out.puts "  #{slice.map { |code, u| "{#{hex(code)}, #{hex(u)}}," }.join(' ')}" }
      out.puts '  {0, 0},' if @reverse.empty?
      out.puts '};'
      out.puts

      # The slots, as `{first, last, index of the slot}` sorted by `first`.
      @slot_ranges = @cs.slots.each_with_index.flat_map { |(_, ranges), i| ranges.map { [it.begin, it.end, i] } }.sort
      out.puts "static const uint32_t #{@prefix}_SLOT_RANGES[] = {"
      @slot_ranges.each_slice(4) { |slice| out.puts "  #{slice.map { |a, b, i| "#{hex(a)}, #{hex(b)}, #{i}," }.join(' ')}" }
      out.puts '  0, 0, 0,' if @slot_ranges.empty?
      out.puts '};'
      out.puts
    end

    # Capitalize gives the titlecase of every character, as the titlecase of ⅻ
    # is Ⅻ. With :turkic, a result out of the charset falls back to the ordinary
    # one.
    def sequence_case_maps
      case_map = @case_map
      maps = []
      @cs.sequences.sort.each do |code, seq|
        CompatRules::CASE_MAP_OPS.each do |op|
          %w[none turkic].each do |option|
            to = [option == 'turkic' ? :turkic : nil, nil].uniq.filter_map do |language|
              mapped = seq.flat_map do |c|
                case op
                when 'upcase' then case_map.case_map(:upper, [c], language:)
                when 'downcase' then case_map.case_map(:lower, [c], language:)
                when 'capitalize' then case_map.case_map(:title, [c], language:)
                when 'swapcase' then case_map.case_map(:swap, [c], language:)
                else case_map.fold([c], mode: :full, language:)
                end
              end
              # A sequence that does not change stays at its own code (not the
              # smallest code of the same sequence).
              mapped == seq ? code : @code_of_sequence[mapped]
            end.first
            maps << [code, op, option, to] if to && to != code
          end
        end
      end
      maps
    end

    # The case mapping of the codes mapped to a sequence, and the sequences.
    def write_sequences(out)
      @sequence_case_maps = sequence_case_maps
      unless @sequence_case_maps.empty?
        out.puts "static const ink_charset_case_map_t #{@prefix}_CASE_MAPS[] = {"
        @sequence_case_maps.each do |code, op, option, to|
          out.puts "  {#{hex(code)}, NK_CASE_MAP_#{op.upcase}, INK_CHARSET_CASE_MAP_OPTION_#{option.upcase}, 1, #{to_initializer([to])}},"
        end
        out.puts '};'
        out.puts
        out.puts "static const ink_case_map_table_t #{@prefix}_SEQUENCE_CASE_MAPS = {"
        out.puts '  .format_version = INK_CHARSET_FORMAT_VERSION,'
        out.puts "  .count = #{@sequence_case_maps.size},"
        out.puts "  .entries = #{@prefix}_CASE_MAPS,"
        out.puts '  .bytes = NULL,'
        out.puts '};'
        out.puts
      end

      out.puts "static const uint32_t #{@prefix}_SEQUENCE_CODES[] = {"
      @cs.sequences.keys.sort.each_slice(8) { |slice| out.puts "  #{slice.map { hex(it) }.join(', ')}," }
      out.puts '  0,' if @cs.sequences.empty?
      out.puts '};'
      out.puts

      # For the grapheme clusters.
      return if @cs.sequences.empty?

      out.puts "// The characters of the codes mapped to a sequence, without Apple's transcoding hints."
      out.puts "static const uint32_t #{@prefix}_SEQUENCE_CHARS[][INK_CHARSET_SEQUENCE_MAX_CHARS] = {"
      @cs.sequences.sort.each do |code, seq|
        chars = seq.reject { APPLE_TRANSCODING_HINTS.cover?(it) }
        raise format('the sequence of 0x%X has no character', code) if chars.empty?
        raise format('the sequence of 0x%X is too long', code) if chars.size > 4 || chars.include?(0)

        out.puts "  {#{chars.map { hex(it) }.join(', ')}}, // #{hex(code)}"
      end
      out.puts '};'
      out.puts
    end

    # The valid codes, with the area of the linear ranges as one range, and the
    # private use codes.
    def write_valid(out)
      @ascii_identity = (0x00..0x7F).all? { (@cs.unicode[it] || @linear_unicode_of.call(it)) == it }

      linear_valid = @cs.linear ? [@cs.linear[:valid]].flatten : []
      @valid_ranges = ranges_of(@valid.reject { |code| linear_valid.any? { it.cover?(code) } })
      @valid_ranges.concat(linear_valid.map { [it.begin, it.end] })
      @valid_ranges.sort!
      if @cs.linear
        out.puts "static const ink_charset_linear_range_t #{@prefix}_LINEAR_RANGES[] = {"
        @cs.linear[:ranges].each { |first, last, u| out.puts "  {#{first}, #{last}, #{hex(u)}}," }
        out.puts '};'
        out.puts
        @linear_exceptions = @cs.linear.fetch(:exceptions, {}).sort
        out.puts "static const ink_charset_mapping_t #{@prefix}_LINEAR_EXCEPTIONS[] = {"
        @linear_exceptions.each { |index, u| out.puts "  {#{index}, #{hex(u)}}," }
        out.puts '  {0, 0},' if @linear_exceptions.empty?
        out.puts '};'
        out.puts
      end
      [['VALID', @valid_ranges], ['PRIVATE_USE', ranges_of(@private_use)]].each do |label, ranges|
        out.puts "static const uint32_t #{@prefix}_#{label}[] = {"
        ranges.each_slice(4) { |slice| out.puts "  #{slice.map { |a, b| "#{hex(a)}, #{hex(b)}," }.join(' ')}" }
        out.puts '  0, 0,' if ranges.empty?
        out.puts '};'
        out.puts
      end
    end

    # The sets of properties given directly, and their codes.
    def write_direct_props(out)
      @direct_sets = @cs.direct_props.values.uniq.sort
      return if @direct_sets.empty?

      @direct_sets.each_with_index do |set, i|
        like = DIRECT_PROPS_SETS.fetch(set)
        char_props = catalog.char_props.select { it.range_set.include?(like) && !DIRECT_PROPS_EXCLUDED.match?(it.constant_name) }
        out.puts "// #{set}: #{char_props.map(&:constant_name).join(' ')}"
        out.puts "static const uint16_t #{@prefix}_DIRECT_PROPS_#{i}[] = {#{char_props.map(&:id).sort.join(', ')}};"
      end
      out.puts "static const ink_charset_direct_props_t #{@prefix}_DIRECT_PROPS_SETS[] = {"
      @direct_sets.each_with_index do |_, i|
        out.puts "  {sizeof(#{@prefix}_DIRECT_PROPS_#{i}) / sizeof(uint16_t), #{@prefix}_DIRECT_PROPS_#{i}},"
      end
      out.puts '};'
      out.puts
      out.puts "static const ink_charset_direct_props_code_t #{@prefix}_DIRECT_PROPS_CODES[] = {"
      @cs.direct_props.sort.each_slice(4) do |slice|
        out.puts "  #{slice.map { |code, set| "{#{hex(code)}, #{@direct_sets.index(set)}}," }.join(' ')}"
      end
      out.puts '};'
      out.puts
    end

    def write_folds(out)
      out.puts "static const ink_charset_fold_t #{@prefix}_FOLDS[] = {"
      @folds.each do |fold|
        flags = fold.full_only ? 'INK_CHARSET_FOLD_FULL_ONLY' : '0'
        out.puts "  {#{hex(fold.code)}, #{flags}, #{fold.to.size}, #{to_initializer(fold.to)}},"
      end
      out.puts '  {0, 0, 0, {0, 0, 0}},' if @folds.empty?
      out.puts '};'
      out.puts

      out.puts "static const ink_charset_unfold_t #{@prefix}_UNFOLDS[] = {"
      @unfolds.each do |fold|
        flags = fold.full_only ? 'INK_CHARSET_FOLD_FULL_ONLY' : '0'
        out.puts "  {#{to_initializer(fold.to)}, #{flags}, #{fold.to.size}, #{hex(fold.code)}},"
      end
      out.puts '  {{0, 0, 0}, 0, 0, 0},' if @unfolds.empty?
      out.puts '};'
      out.puts
    end

    # The codes that begin a constant name, by Upper and Lower of their
    # characters as the properties of a mapped charset at run time. With the
    # code points as themselves, only the codes out of the linear ranges.
    def write_constant_start(out)
      cs = @cs
      upper_u = catalog.char_props.find { it.constant_name == 'UPPER' }
      lower_u = catalog.char_props.find { it.constant_name == 'LOWER' }
      direct_has = lambda do |code, char_prop|
        set = cs.direct_props[code]
        set && char_prop.range_set.include?(DIRECT_PROPS_SETS.fetch(set))
      end
      unicode_of = lambda do |code|
        @forward[code] || (@unicode_form ? @linear_unicode_of.call(code) : (@linear_unicode[code] if cs.linear))
      end
      has = lambda do |code, char_prop|
        u = unicode_of.call(code)
        u ? char_prop.range_set.include?(u) : direct_has.call(code, char_prop)
      end
      upper = @forward.keys.select { |code| upper_u.range_set.include?(@forward[code]) }.map { [it, it] }
      upper += cs.direct_props.keys.select { direct_has.call(it, upper_u) }.map { [it, it] }
      if cs.linear && !@unicode_form
        # The uppercase characters of the linear ranges and of their exceptions.
        cs.linear[:ranges].each do |first, last, base|
          upper_u.range_set.each_range do |r|
            from = [r.begin, base].max
            to = [r.end, base + last - first].min
            (from..to).each do |u|
              code = linear_code(cs.linear[:form], first + u - base)
              upper << [code, code]
            end
          end
        end
        cs.linear.fetch(:exceptions, {}).each do |index, u|
          code = linear_code(cs.linear[:form], index)
          upper << [code, code] if upper_u.range_set.include?(u)
        end
      end
      constant_start = ConstantStart.set(
        upper:,
        folded: ConstantStart.changed_by_folding(@folds),
        lower: ->(code) { has.call(code, lower_u) }
      )
      # With the code points as themselves, `nk_encoding_starts_constant` looks up
      # the set only by its ranges above 0xFF.
      raise 'a code below 0x100 begins a constant name out of the linear ranges' if @unicode_form && constant_start.any? { |a, _| a <= 0xFF }

      ConstantStart.write(out, @prefix, "#{@prefix}_CONSTANT_START", constant_start, static: true)
      out.puts
    end

    # The properties of strings of emoji in the codes of the charset. With the
    # code points as themselves, they are built at run time into the host's
    # cache.
    def write_string_props(out)
      @has_string_props = false
      unless @unicode_form
        string_props = Unicode::StringProps.charset_strings(@cs, Unicode::StringProps.load(@version), linear_code_of: @linear_code_of)
        @has_string_props = string_props.values.any?(&:any?)
      end
      return unless @has_string_props

      out.puts '// The properties of strings of emoji.'
      Unicode::StringProps.write_table(out, "#{@prefix}_STRING_PROPS", string_props)
      out.puts
    end

    def write_charset(out)
      out.puts "const ink_charset_t #{@symbol} = {"
      out.puts '  .format_version = INK_CHARSET_FORMAT_VERSION,'
      out.puts '  .kind = INK_CHARSET_KIND_MAPPED,'
      out.puts "  .unicode_codes = #{@unicode_form ? 'true' : 'false'},"
      out.puts "  .scheme = #{@scheme},"
      out.puts "  .fold_count = #{@folds.size},"
      out.puts "  .sequence_case_maps = #{@sequence_case_maps.empty? ? 'NULL' : "&#{@prefix}_SEQUENCE_CASE_MAPS"},"
      out.puts "  .constant_start = &#{@prefix}_CONSTANT_START,"
      out.puts "  .folds = #{@prefix}_FOLDS,"
      out.puts "  .unfold_count = #{@unfolds.size},"
      out.puts "  .unfolds = #{@prefix}_UNFOLDS,"
      out.puts "  .mapping_row_count = #{@row_entries.size},"
      out.puts "  .mapping_rows = #{@prefix}_MAPPING_ROWS,"
      out.puts "  .mapping_values = #{@prefix}_MAPPING_VALUES,"
      out.puts "  .mapping_exception_count = #{@exceptions.size},"
      out.puts "  .mapping_exceptions = #{@prefix}_MAPPING_EXCEPTIONS,"
      out.puts "  .reverse_mapping_count = #{@reverse.size},"
      out.puts "  .sequence_count = #{@cs.sequences.size},"
      out.puts "  .sequence_codes = #{@prefix}_SEQUENCE_CODES,"
      out.puts "  .sequence_chars = #{@prefix}_SEQUENCE_CHARS," unless @cs.sequences.empty?
      out.puts "  .reverse_mappings = #{@prefix}_REVERSE_MAPPINGS,"
      out.puts "  .ascii_identity = #{@ascii_identity},"
      if @cs.linear
        out.puts "  .linear_form = #{@cs.linear[:form]},"
        out.puts "  .linear_range_count = #{@cs.linear[:ranges].size},"
        out.puts "  .linear_ranges = #{@prefix}_LINEAR_RANGES,"
        out.puts "  .linear_exception_count = #{@linear_exceptions.size},"
        out.puts "  .linear_exceptions = #{@prefix}_LINEAR_EXCEPTIONS,"
      end
      out.puts "  .valid_count = #{@valid_ranges.size},"
      out.puts "  .valid = #{@prefix}_VALID,"
      out.puts "  .private_use_count = #{ranges_of(@private_use).size},"
      out.puts "  .private_use = #{@prefix}_PRIVATE_USE,"
      unless @direct_sets.empty?
        out.puts "  .direct_props_code_count = #{@cs.direct_props.size},"
        out.puts "  .direct_props_codes = #{@prefix}_DIRECT_PROPS_CODES,"
        out.puts "  .direct_props_sets = #{@prefix}_DIRECT_PROPS_SETS,"
      end
      out.puts "  .slot_range_count = #{@slot_ranges.size},"
      out.puts "  .slot_ranges = #{@prefix}_SLOT_RANGES,"
      out.puts "  .string_props = &#{@prefix}_STRING_PROPS," if @has_string_props
      out.puts '};'
    end
  end
end
