# frozen_string_literal: true

# The source of truth of the compat charsets (compat-and-consistent-charsets): correct data and the rules
# of the quirks kept for compatibility with Ruby (Onigmo).
#
# - Correct data: the Unicode Character Database, and the mapping tables of
#   the coded character sets in `tools/compat/mappings/` (taken from their
#   original sources, not from Ruby). A code has the properties, the case
#   folding and the case mapping of its Unicode character, restricted to the
#   characters of the charset (consistent-charset-case-fold).
# - Alignments: where the original tables and Ruby's converters disagree,
#   Naraku follows Ruby's converter (`CONVERTER_ALIGNMENTS`, each with its
#   source in Ruby's conversion tables).
# - Quirks: the behaviors of Onigmo that differ from the correct data and are
#   kept for compatibility (`QUIRKS`). Each quirk has its meaning and where it
#   comes from in Onigmo. The behaviors that `behavior-changes.md` fixes (e.g.
#   shift-jis-halfwidth-katakana-property) are simply not listed as quirks.
#
# Nothing here is extracted from Ruby's behavior. Used by
# `tools/gen_compat_charset.rb` (the build) and by the tests.

require_relative 'unicode/cprop_catalog'
require_relative 'unicode/case_map'
require_relative 'compat_charset'
require_relative 'carrier_emoji'

module CompatRules
  MAPPINGS_DIR = File.expand_path('compat/mappings', __dir__)
  # The version of the UCD for EmojiSources.txt (as the Rakefile).
  UNICODE_VERSION = '17.0.0'

  # A quirk: `id`, the charsets it applies to, the rule, its meaning, and its source in Onigmo.
  Quirk = Struct.new(:id, :charsets, :rule, :meaning, :source, keyword_init: true)

  QUIRKS = [
    Quirk.new(
      id: 'punct-property-is-posix-punct',
      charsets: %w[ascii iso_8859_1 shift_jis euc_jp windows_31j],
      rule: '`\p{Punct}` is the same set as `[[:punct:]]` (XPosixPunct: punctuation and symbols such as `$+<=>^`|~`).',
      meaning: 'In non-Unicode encodings, Onigmo has only the POSIX classes, and the name `Punct` names the POSIX class. ' \
               'In Unicode encodings, `\p{Punct}` is General_Category=Punctuation.',
      source: 'regenc.c: onigenc_minimum_property_name_to_ctype maps "Punct" to ONIGENC_CTYPE_PUNCT, ' \
              'whose bit in the ctype tables is the POSIX punct.'
    ),
    Quirk.new(
      id: 'iso-8859-1-superscript-fraction-word',
      charsets: %w[iso_8859_1],
      rule: 'The superscripts ¹²³ (0xB9, 0xB2, 0xB3) and the fractions ¼½¾ (0xBC..0xBE), i.e. General_Category=No, are `[[:word:]]`.',
      meaning: 'Onigmo\'s hand-written table of ISO-8859-1 marks them as word characters. In Unicode, `\w` does not contain No.',
      source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.'
    ),
    Quirk.new(
      id: 'iso-8859-1-soft-hyphen-section-pilcrow-punct',
      charsets: %w[iso_8859_1],
      rule: 'SOFT HYPHEN (0xAD) is `[[:punct:]]`, and § (0xA7) and ¶ (0xB6) are not.',
      meaning: 'Onigmo\'s hand-written table. In Unicode, SOFT HYPHEN is Cf, and § and ¶ are Po.',
      source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.'
    ),
    Quirk.new(
      id: 'iso-8859-1-nel-not-space',
      charsets: %w[iso_8859_1],
      rule: 'NEXT LINE (0x85) is not `[[:space:]]`.',
      meaning: 'Onigmo\'s hand-written table. In Unicode, U+0085 is White_Space.',
      source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.'
    ),
    Quirk.new(
      id: 'shift-jis-multibyte-word-graph-print-only',
      charsets: %w[shift_jis windows_31j],
      rule: 'Every non-ASCII character (the single-byte katakana 0xA1..0xDF and every double-byte character, ' \
            'including the ones without a Unicode mapping) is `[[:word:]]`, `[[:graph:]]` and `[[:print:]]`, ' \
            'and has no other POSIX class (alpha, alnum, digit, upper, lower, punct, space, blank, xdigit, cntrl, ascii).',
      meaning: 'Onigmo does not know the characters of Shift_JIS; it decides the POSIX classes of non-ASCII by the byte length only.',
      source: 'enc/shift_jis.h: is_code_ctype returns TRUE for word, graph and print (CTYPE_IS_WORD_GRAPH_PRINT) ' \
              'and FALSE for the others when code >= 128.'
    ),
    Quirk.new(
      id: 'jis-script-properties-by-jisx0208-rows',
      charsets: %w[shift_jis euc_jp windows_31j],
      rule: 'The six JIS properties are the Unicode Script restricted to rows of JIS X 0208: ' \
            'Hiragana to row 4; Katakana to row 5 (and the single-byte katakana); Han to rows 16..84 and 1-24 (仝); ' \
            'Latin to ASCII and row 3; Greek to row 6; Cyrillic to row 7. ' \
            'So the symbols of rows 1 and 2 (ゝゞヽヾ々〆〇Å etc.) are not in them, except 仝.',
      meaning: 'Onigmo has hand-written ranges of these properties for the kana, kanji, and letter rows of JIS X 0208.',
      source: 'enc/shift_jis.h: CR_Hiragana, CR_Katakana, CR_Han, CR_Latin, CR_Greek, CR_Cyrillic ' \
              '(CR_Han starts at 0x8157, which is 1-24).'
    ),
    Quirk.new(
      id: 'shift-jis-string-case-map-ascii-only',
      charsets: %w[shift_jis windows_31j],
      rule: 'The case mapping of strings (String#upcase and so on) changes only ASCII characters. ' \
            '(The case folding of regular expressions is the correct data: full-width letters, Greek and Cyrillic fold.)',
      meaning: 'Onigmo\'s Shift_JIS has the case folding tables for `/i`, but its case mapping is ASCII-only.',
      source: 'enc/shift_jis.c: the case_map of the encoding is onigenc_ascii_only_case_map.'
    ),
    Quirk.new(
      id: 'euc-jp-multibyte-word-graph-print-only',
      charsets: %w[euc_jp],
      rule: 'Every non-ASCII character (SS2, double-byte and SS3 characters, including the ones without a Unicode ' \
            'mapping) is `[[:word:]]`, `[[:graph:]]` and `[[:print:]]`, and has no other POSIX class.',
      meaning: 'As shift-jis-multibyte-word-graph-print-only: Onigmo decides the POSIX classes of non-ASCII by the byte length only.',
      source: 'enc/euc_jp.c: is_code_ctype returns TRUE for word, graph and print (CTYPE_IS_WORD_GRAPH_PRINT) ' \
              'when code_to_mbclen(code) > 1.'
    ),
    Quirk.new(
      id: 'euc-jp-string-case-map-ascii-only',
      charsets: %w[euc_jp],
      rule: 'The case mapping of strings changes only ASCII characters.',
      meaning: 'As shift-jis-string-case-map-ascii-only.',
      source: 'enc/euc_jp.c: the case_map of the encoding is onigenc_ascii_only_case_map.'
    ),
    Quirk.new(
      id: 'euc-jp-case-fold-jisx0208-only',
      charsets: %w[euc_jp],
      rule: 'The case folding of regular expressions is only among ASCII and JIS X 0208 (the codes up to 0xFFFF): ' \
            'the characters of JIS X 0212 (after 0x8F, e.g. the Latin letters with diacritics and the Greek letters ' \
            'with tonos) do not fold, and Å of JIS X 0208 (0xA2F2) does not fold to å of JIS X 0212.',
      meaning: 'Onigmo\'s EUC-JP has hand-written case folding of the full-width Latin, Greek and Cyrillic rows of ' \
               'JIS X 0208 only.',
      source: 'enc/euc_jp.c: CaseFoldMap and get_lower_case / get_upper_case (rows 3, 6 and 7 of JIS X 0208).'
    ),
    Quirk.new(
      id: 'windows-31j-case-fold-jisx0208-only',
      charsets: %w[windows_31j],
      rule: 'The case folding of regular expressions is only among ASCII and the rows of JIS X 0208: the Roman ' \
            'numerals of the NEC special characters (row 13) and of the IBM extensions do not fold.',
      meaning: 'Onigmo\'s Windows-31J shares the hand-written case folding of Shift_JIS (rows 3, 6 and 7).',
      source: 'enc/shift_jis.h (with ENC_CP932, enc/windows_31j.c): CaseFoldMap and get_lower_case / get_upper_case.'
    ),
  ].freeze

  # Where the original mapping tables and Ruby's converters disagree, Naraku
  # follows Ruby's converter. Each alignment changes one code of a charset from
  # the Unicode code point of the original table to the one of Ruby's converter.
  Alignment = Struct.new(:id, :charset, :code, :from, :to, :reason, :source, keyword_init: true)

  CONVERTER_ALIGNMENTS = [
    Alignment.new(
      id: 'shift-jis-0x815c-em-dash', charset: 'shift_jis', code: 0x815C, from: 0x2015, to: 0x2014,
      reason: 'JIS X 0208 1-29 (the dash) is HORIZONTAL BAR in JIS0208.TXT, but EM DASH in Ruby. ' \
              'Ruby maps both U+2014 and U+2015 back to 1-29, so the round trip is kept.',
      source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x213D = 0x2014" ' \
              '(the Shift_JIS converter, enc/trans/japanese_sjis.trans, decodes with JISX0208:1990/UCS).'
    ),
    Alignment.new(
      id: 'shift-jis-0x815f-fullwidth-reverse-solidus', charset: 'shift_jis', code: 0x815F, from: 0x005C, to: 0xFF3C,
      reason: 'JIS X 0208 1-32 (the reverse solidus) is U+005C in JIS0208.TXT, which collides with ASCII 0x5C ' \
              '(0x00..0x7F are ASCII in Naraku and Ruby). Ruby maps it to FULLWIDTH REVERSE SOLIDUS.',
      source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x2140 = 0xFF3C".'
    ),
    Alignment.new(
      id: 'euc-jp-0xa1bd-em-dash', charset: 'euc_jp', code: 0xA1BD, from: 0x2015, to: 0x2014,
      reason: 'The same as shift-jis-0x815c-em-dash (JIS X 0208 1-29).',
      source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x213D = 0x2014" ' \
              '(the EUC-JP converter, enc/trans/japanese_euc.trans, decodes with JISX0208:1990/UCS).'
    ),
    Alignment.new(
      id: 'euc-jp-0xa1c0-fullwidth-reverse-solidus', charset: 'euc_jp', code: 0xA1C0, from: 0x005C, to: 0xFF3C,
      reason: 'The same as shift-jis-0x815f-fullwidth-reverse-solidus (JIS X 0208 1-32).',
      source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x2140 = 0xFF3C".'
    ),
    Alignment.new(
      id: 'jis-x0213-1-17-fullwidth-macron', charset: 'euc_jis_2004', code: 0xA1B1, from: 0x203E, to: 0xFFE3,
      reason: 'JIS X 0213 1-17 is OVERLINE in the EUC-JIS-2004 table of x0213.org, but FULLWIDTH MACRON in Ruby (as JIS ' \
              'X 0208 in Ruby) and in the Shift_JIS-2004 table of x0213.org.',
      source: 'Ruby enc/trans/JIS/JISX0213-1%UCS@BMP.src: "0x2131 = 0xFFE3".'
    ),
    Alignment.new(
      id: 'jis-x0213-1-79-fullwidth-yen', charset: 'euc_jis_2004', code: 0xA1EF, from: 0x00A5, to: 0xFFE5,
      reason: 'JIS X 0213 1-79 is YEN SIGN in the EUC-JIS-2004 table of x0213.org, but FULLWIDTH YEN SIGN in Ruby (as ' \
              'JIS X 0208 in Ruby) and in the Shift_JIS-2004 table of x0213.org.',
      source: 'Ruby enc/trans/JIS/JISX0213-1%UCS@BMP.src: "0x216F = 0xFFE5".'
    ),
    # The emoji of the Japanese mobile carriers, where Ruby's converters
    # (through UTF8-DoCoMo and so on, enc/trans/emoji-exchange-tbl.rb) and
    # EmojiSources.txt disagree.
    *%w[sjis_docomo:F9A7 sjis_kddi:F65A sjis_softbank:F961].map do |spec|
      charset, code = spec.split(':')
      Alignment.new(
        id: 'carrier-emoji-heavy-exclamation-mark-ornament', charset:, code: code.hex, from: 0x2757, to: 0x2762,
        reason: 'The exclamation mark of the carriers is HEAVY EXCLAMATION MARK SYMBOL in EmojiSources.txt, but HEAVY ' \
                'EXCLAMATION MARK ORNAMENT in Ruby.',
        source: 'Ruby enc/trans/emoji-exchange-tbl.rb: "[HEAVY EXCLAMATION MARK ORNAMENT] U+E702 -> U+2762" (and the ' \
                'ones of KDDI and SoftBank).'
      )
    end,
    *%w[sjis_kddi:F3D1 sjis_softbank:FBB0].map do |spec|
      charset, code = spec.split(':')
      Alignment.new(
        id: 'carrier-emoji-flag-gb-as-uk', charset:, code: code.hex, from: [0x1F1EC, 0x1F1E7], to: [0x1F1FA, 0x1F1F0],
        reason: 'The flag of the United Kingdom is the regional indicators GB in EmojiSources.txt, but UK in Ruby.',
        source: 'Ruby enc/trans/emoji-exchange-tbl.rb: "[REGIONAL INDICATOR SYMBOL LETTERS GB] U+EB10 -> U+1F1FA ' \
                'U+1F1F0" (and the one of SoftBank).'
      )
    end,
  ].freeze

  # The properties of the compat charsets: [constant name, name of `\p{...}`, named].
  POSIX_PROPS = [
    %w[ALPHA Alpha], %w[BLANK Blank], %w[CNTRL Cntrl], %w[DIGIT Digit], %w[GRAPH Graph], %w[LOWER Lower],
    %w[PRINT Print], ['XPOSIXPUNCT', 'XPosixPunct', false], %w[SPACE Space], %w[UPPER Upper], %w[XDIGIT XDigit],
    %w[WORD Word], %w[ALNUM Alnum], %w[ASCII ASCII], %w[PUNCT Punct]
  ].map { |const, name, named = true| [const, name, named] }.freeze

  JIS_PROPS = [
    %w[SCRIPT_LATIN Latin], %w[SCRIPT_GREEK Greek], %w[SCRIPT_CYRILLIC Cyrillic],
    %w[SCRIPT_HIRAGANA Hiragana], %w[SCRIPT_KATAKANA Katakana], %w[SCRIPT_HAN Han]
  ].map { |const, name| [const, name, true] }.freeze

  # jis-script-properties-by-jisx0208-rows: the rows of JIS X 0208 (or :ascii, :kana, or [row, cell]) of each JIS property.
  JIS_ROWS = {
    'SCRIPT_HIRAGANA' => [4],
    'SCRIPT_KATAKANA' => [5, :kana],
    'SCRIPT_HAN' => [*16..84, [1, 24]],
    'SCRIPT_LATIN' => [:ascii, 3],
    'SCRIPT_GREEK' => [6],
    'SCRIPT_CYRILLIC' => [7],
  }.freeze

  # The rows of the extensions of Windows-31J in its JIS properties
  # (jis-script-properties-by-jisx0208-rows): Han also in the NEC-selected IBM
  # extensions (rows 89..92) and the IBM extensions (rows 115..119).
  JIS_CP932_ROWS = {
    'SCRIPT_HAN' => [*89..92, *115..119],
  }.freeze

  # The codes of JIS X 0212 in the JIS properties of EUC-JP
  # (jis-script-properties-by-jisx0208-rows): only Han, the codes of rows 16..77
  # up to 77-83 (0x8FEDF3), mapped or not.
  JIS_X0212_CODES = {
    'SCRIPT_HAN' => 0x8FB0A1..0x8FEDF3,
  }.freeze

  # The characters of a charset: `codes` (all valid codes, sorted), `unicode`
  # (code => Unicode code point, for the mapped ones), and `place` (code =>
  # :ascii, :kana, or [row, cell] of JIS X 0208).
  # `sequences` (code => Unicode code points) are the codes mapped to a
  # sequence of characters (JIS X 0213): not in `unicode`, and without case.
  # `unconverted` (code => reason) are the codes that Ruby's converter does not
  # convert, by the reason of unmappable-codes-by-reason (for check_mappings).
  Charset = Struct.new(:name, :encoding, :codes, :unicode, :place, :sequences, :unconverted, keyword_init: true) do
    def initialize(**) = super(sequences: {}, unconverted: {}, **)
  end

  CASE_MAP_OPS = {
    'upcase' => :upper, 'downcase' => :lower, 'capitalize' => :title, 'swapcase' => :swap, 'fold' => :fold
  }.freeze

  module_function

  # Reads a table of x0213.org: `[code, [code points]]` (one or a sequence),
  # without the lines of the reserved codes.
  def read_x0213(file)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#')

      code, unicode = line.split
      next unless unicode&.start_with?('U+')

      [code.hex, unicode.delete_prefix('U+').split('+').map(&:hex)]
    end
  end

  def read_mapping(file, columns)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#')

      fields = line.split
      # A line without a mapping (e.g. "0x81 #DBCS LEAD BYTE" of CP932.TXT) is not an entry.
      next if fields.size < columns || fields.first(columns).any? { !it.start_with?('0x') }

      fields.first(columns).map(&:hex)
    end
  end

  def charset(name)
    case name
    when 'ascii'
      codes = (0x00..0x7F).to_a
      Charset.new(name:, encoding: 'US-ASCII', codes:, unicode: codes.to_h { [it, it] }, place: codes.to_h { [it, :ascii] })
    when 'iso_8859_1'
      unicode = read_mapping('8859-1.TXT', 2).to_h
      codes = unicode.keys.sort
      Charset.new(name:, encoding: 'ISO-8859-1', codes:, unicode:, place: {})
    when 'shift_jis'
      unicode = {}
      place = {}
      (0x00..0x7F).each do |code|
        unicode[code] = code
        place[code] = :ascii
      end
      read_mapping('JIS0201.TXT', 2).each do |code, u|
        next unless code.between?(0xA1, 0xDF)

        unicode[code] = u
        place[code] = :kana
      end
      read_mapping('JIS0208.TXT', 3).each do |sjis, jis, u|
        unicode[sjis] = u
        place[sjis] = [(jis >> 8) - 0x20, (jis & 0xFF) - 0x20]
      end
      align(name, unicode)
      # Every double-byte code of the Shift_JIS structure is a valid character, mapped or not.
      double = [*0x81..0x9F, *0xE0..0xFC].product([*0x40..0x7E, *0x80..0xFC]).map { |lead, trail| (lead << 8) | trail }
      codes = (unicode.keys + double).uniq.sort
      Charset.new(name:, encoding: 'Shift_JIS', codes:, unicode:, place:)
    when 'windows_31j'
      unicode = {}
      place = {}
      read_mapping('CP932.TXT', 2).each do |code, u|
        unicode[code] = u
        place[code] =
          if code < 0x80 then :ascii
          elsif code < 0x100 then :kana
          else sjis_row_cell(code)
          end
      end
      # windows-31j-user-defined-area-to-private-use: Ruby's converter (as
      # Microsoft's) maps the user-defined area 0xF040..0xF9FC to the private
      # use area U+E000..U+E757 in order; CP932.TXT does not list it.
      [*0xF0..0xF9].product([*0x40..0x7E, *0x80..0xFC]).each_with_index do |(lead, trail), index|
        unicode[(lead << 8) | trail] = 0xE000 + index
      end
      align(name, unicode)
      # Every double-byte code of the Shift_JIS structure is a valid character, mapped or not.
      SHIFT_JIS_DOUBLE_CODES.each { place[it] ||= sjis_row_cell(it) }
      codes = (unicode.keys + SHIFT_JIS_DOUBLE_CODES).uniq.sort
      Charset.new(name:, encoding: 'Windows-31J', codes:, unicode:, place:)
    when 'sjis_docomo', 'sjis_kddi', 'sjis_softbank'
      CarrierEmoji.charset(name, charset('windows_31j'))
    when 'eucjp_ms'
      # eucJP-ms of TOG/JVC CDE/Motif Technical WG ("Microsoft Windows 3.51
      # style"): the tables eucJP-0201A, -0208M, -0212M, -13th, -udc and -ibmext.
      unicode = {}
      (0x00..0x7F).each { unicode[it] = it }
      %w[eucJP-0201A eucJP-0208M eucJP-0212M eucJP-13th eucJP-udc eucJP-ibmext].each do |table|
        read_mapping("eucjp-ms/#{table}.txt", 2).each { |code, u| unicode[code] = u }
      end
      align(name, unicode)
      codes = (unicode.keys + EUC_JP_CODES).uniq.sort
      Charset.new(name:, encoding: 'eucJP-ms', codes:, unicode:, place: {})
    when 'cp51932'
      # CP51932: the characters of Windows-31J in the rows 1..94 (CP932.TXT),
      # in the EUC form, and the katakana after SS2.
      unicode = {}
      (0x00..0x7F).each { unicode[it] = it }
      read_mapping('CP932.TXT', 2).each do |code, u|
        if code.between?(0xA1, 0xDF)
          unicode[0x8E00 | code] = u
        elsif code > 0xFF
          row, cell = sjis_row_cell(code)
          unicode[((row + 0xA0) << 8) | (cell + 0xA0)] = u if row <= 94
        end
      end
      align(name, unicode)
      codes = (unicode.keys + EUC_JP_CODES).uniq.sort
      Charset.new(name:, encoding: 'CP51932', codes:, unicode:, place: {})
    when 'shift_jis_2004', 'euc_jis_2004'
      # JIS X 0213:2004 (x0213.org). 0x00..0x7F are ASCII (not the JIS X 0201
      # Roman of the table), and the single bytes that are not characters of
      # the scheme (SS2, SS3 and C1 of EUC) are not entries.
      euc = name == 'euc_jis_2004'
      unicode = {}
      sequences = {}
      (0x00..0x7F).each { unicode[it] = it }
      read_x0213(euc ? 'euc-jis-2004-std.txt' : 'sjis-0213-2004-std.txt').each do |code, us|
        next if code < 0x80 || (euc && code < 0x100)

        us.size == 1 ? unicode[code] = us[0] : sequences[code] = us
      end
      align(name, unicode)
      codes = (unicode.keys + (euc ? EUC_JP_CODES : SHIFT_JIS_DOUBLE_CODES)).uniq.sort
      Charset.new(name:, encoding: euc ? 'EUC-JIS-2004' : 'Shift_JIS-2004', codes:, unicode:, place: {}, sequences:)
    when 'euc_jp'
      unicode = {}
      place = {}
      (0x00..0x7F).each do |code|
        unicode[code] = code
        place[code] = :ascii
      end
      read_mapping('JIS0201.TXT', 2).each do |code, u|
        next unless code.between?(0xA1, 0xDF)

        unicode[0x8E00 | code] = u
        place[0x8E00 | code] = :kana
      end
      read_mapping('JIS0208.TXT', 3).each do |_sjis, jis, u|
        unicode[jis | 0x8080] = u
        place[jis | 0x8080] = [(jis >> 8) - 0x20, (jis & 0xFF) - 0x20]
      end
      read_mapping('JIS0212.TXT', 2).each do |jis, u|
        unicode[0x8F8080 | jis] = u
        place[0x8F8080 | jis] = [:x0212, (jis >> 8) - 0x20, (jis & 0xFF) - 0x20]
      end
      align(name, unicode)
      # Every code of the EUC-JP structure is a valid character, mapped or not.
      codes = (unicode.keys + EUC_JP_CODES).uniq.sort
      Charset.new(name:, encoding: 'EUC-JP', codes:, unicode:, place:)
    else
      raise ArgumentError, "unknown compat charset: #{name}"
    end
  end

  # The codes of the multibyte characters of the EUC-JP structure (SS2, the
  # double-byte ones and SS3).
  EUC_JP_TRAIL = (0xA1..0xFE).to_a.freeze
  EUC_JP_CODES = (EUC_JP_TRAIL.map { 0x8E00 | it } + EUC_JP_TRAIL.product(EUC_JP_TRAIL).map { |a, b| (a << 8) | b } +
                  EUC_JP_TRAIL.product(EUC_JP_TRAIL).map { |a, b| 0x8F0000 | (a << 8) | b }).freeze
  # The double-byte codes of the Shift_JIS structure.
  SHIFT_JIS_DOUBLE_CODES =
    [*0x81..0x9F, *0xE0..0xFC].product([*0x40..0x7E, *0x80..0xFC]).map { |l, t| (l << 8) | t }.freeze

  # The row and the cell of a double-byte Shift_JIS code (rows beyond 94 for
  # the codes from 0xF040, as the user-defined area and the IBM extensions).
  def sjis_row_cell(code)
    lead = code >> 8
    trail = code & 0xFF
    row = ((lead <= 0x9F ? lead - 0x81 : lead - 0xC1) * 2) + 1
    cell = trail - (trail >= 0x80 ? 0x41 : 0x40) + 1
    cell > 94 ? [row + 1, cell - 94] : [row, cell]
  end

  # Whether `code` is ASCII or in the rows 1..84 of JIS X 0208 (Shift_JIS structure).
  def jisx0208_or_ascii?(cs, code)
    place = cs.place[code]
    place == :ascii || (place.is_a?(Array) && place[0].is_a?(Integer) && place[0] <= 84)
  end

  def quirks_for(name) = QUIRKS.select { it.charsets.include?(name) }

  def alignments_for(name) = CONVERTER_ALIGNMENTS.select { it.charset == name }

  # Applies the alignments to Ruby's converters (`CONVERTER_ALIGNMENTS`).
  # An alignment whose `from` and `to` are arrays is of a code mapped to a
  # sequence (in `sequences`).
  def align(name, unicode, sequences = {})
    alignments_for(name).each do |a|
      table = a.from.is_a?(Array) ? sequences : unicode
      raise "#{a.id}: the original table maps #{format('%X', a.code)} to #{table[a.code].inspect}" \
        unless table[a.code] == a.from

      table[a.code] = a.to
    end
  end

  # Builds the compat charset `name`. Returns `[table, case_map_table]`
  # (`CompatCharset::Table` and `CompatCharset::CaseMapTable`).
  #
  # `quirks` is the list of the ids of the quirks to apply (all by default);
  # the tests use it to check that every quirk has an effect.
  def build(name, unicode_version, quirks: nil)
    cs = charset(name)
    quirks = (quirks || quirks_for(name).map(&:id)).to_set
    catalog = Unicode::CpropCatalog.new(unicode_version)
    case_map = Unicode::CaseMap.new(unicode_version)
    by_const = catalog.cprops.to_h { [it.constant_name, it] }
    code_of = {}
    cs.unicode.each { |code, u| code_of[u] ||= code }

    prop_list = POSIX_PROPS + (%w[shift_jis euc_jp windows_31j].include?(name) ? JIS_PROPS : [])
    members = prop_list.to_h do |const, _, _|
      range_set = by_const.fetch(const).range_set
      [const, cs.codes.select { |code| (u = cs.unicode[code]) && range_set.include?(u) }.to_set]
    end

    apply_quirks(cs, members, by_const, quirks)

    props = prop_list.map do |const, prop_name, named|
      CompatCharset::Prop.new(constant_name: const, name: prop_name, named:, ranges: ranges_of(cs.codes, members[const]))
    end

    folds = build_folds(cs, case_map, code_of)
    folds = folds.select { |fold| fold.code <= 0xFFFF && fold.to.all? { it <= 0xFFFF } } if quirks.include?('euc-jp-case-fold-jisx0208-only')
    folds = folds.select { |fold| [fold.code, *fold.to].all? { jisx0208_or_ascii?(cs, it) } } if quirks.include?('windows-31j-case-fold-jisx0208-only')
    table = CompatCharset::Table.new(encoding: cs.encoding, props:, folds:)
    case_maps = CompatCharset::CaseMapTable.new(encoding: cs.encoding, maps: build_case_maps(cs, case_map, code_of, quirks))
    [table, case_maps]
  end

  def apply_quirks(cs, members, by_const, quirks)
    if quirks.include?('iso-8859-1-superscript-fraction-word')
      other_number = by_const.fetch('GENERAL_CATEGORY_OTHER_NUMBER').range_set
      members['WORD'] |= cs.codes.select { (u = cs.unicode[it]) && other_number.include?(u) }
    end

    members['XPOSIXPUNCT'] = (members['XPOSIXPUNCT'] | [0xAD]) - [0xA7, 0xB6] if quirks.include?('iso-8859-1-soft-hyphen-section-pilcrow-punct')

    members['SPACE'] -= [0x85] if quirks.include?('iso-8859-1-nel-not-space')

    if quirks.include?('shift-jis-multibyte-word-graph-print-only') || quirks.include?('euc-jp-multibyte-word-graph-print-only')
      non_ascii = cs.codes.select { it >= 0x80 }
      %w[WORD GRAPH PRINT].each { members[it] |= non_ascii }
      %w[ALPHA ALNUM DIGIT UPPER LOWER XPOSIXPUNCT PUNCT SPACE BLANK XDIGIT CNTRL ASCII].each { members[it] -= non_ascii }
    end

    if quirks.include?('jis-script-properties-by-jisx0208-rows')
      JIS_ROWS.each do |const, places|
        places += JIS_CP932_ROWS.fetch(const, []) if cs.name == 'windows_31j'
        x0212 = JIS_X0212_CODES[const]
        members[const] |= cs.codes.select { x0212.cover?(it) } if x0212
        members[const] = members[const].select do |code|
          place = cs.place[code]
          if code > 0xFFFF
            x0212&.cover?(code)
          else
            places.include?(place) || (place.is_a?(Array) && places.include?(place[0]))
          end
        end.to_set
      end
    end

    # punct-property-is-posix-punct last, after the quirks of XPosixPunct.
    members['PUNCT'] = members['XPOSIXPUNCT'].dup if quirks.include?('punct-property-is-posix-punct')
  end

  # Returns the ranges of `members` (a subset of `codes`). Codes that are not
  # valid characters are "don't care", so a range may span them.
  def ranges_of(codes, members)
    ranges = []
    current = nil
    codes.each do |code|
      if members.include?(code)
        current ? current[1] = code : current = [code, code]
      elsif current
        ranges << current
        current = nil
      end
    end
    ranges << current if current
    ranges
  end

  # The case folding of Unicode restricted to the charset (consistent-charset-case-fold): a folding is
  # used only when all its codes are in the charset.
  def build_folds(cs, case_map, code_of)
    folds = []
    cs.codes.each do |code|
      u = cs.unicode[code] or next
      simple = restrict(case_map.fold([u], mode: :simple), code, u, code_of)
      full = restrict(case_map.fold([u], mode: :full), code, u, code_of)
      folds << CompatCharset::Fold.new(code:, to: simple, full_only: false) if simple && simple != [code]
      folds << CompatCharset::Fold.new(code:, to: full, full_only: true) if full && full != [code] && full != simple
    end
    folds
  end

  # The case mapping of strings: the case mapping of Unicode (as Ruby does it:
  # without contexts) restricted to the charset. A mapping is used only when
  # all its codes are in the charset; with `:turkic`, a Turkic mapping out of
  # the charset falls back to the ordinary one.
  def build_case_maps(cs, case_map, code_of, quirks)
    ascii_only = quirks.include?('shift-jis-string-case-map-ascii-only') ||
                 quirks.include?('euc-jp-string-case-map-ascii-only')
    maps = []
    cs.codes.each do |code|
      u = cs.unicode[code] or next
      CASE_MAP_OPS.each do |op, type|
        %w[none ascii turkic].each do |option|
          next if option == 'ascii' && u >= 0x80
          next if ascii_only && u >= 0x80

          to = map_case(case_map, type, code, u, option == 'turkic' ? :turkic : nil, code_of)
          # With the ASCII-only case mapping, a Turkic mapping out of ASCII is the ordinary one.
          to = nil if ascii_only && to&.any? { it >= 0x80 }
          to = map_case(case_map, type, code, u, nil, code_of) if to.nil? && option == 'turkic'
          next if to.nil? || to == [code]

          maps << CompatCharset::CaseMap.new(op:, option:, code:, to:)
        end
      end
    end
    maps
  end

  def map_case(case_map, type, code, u, language, code_of)
    to =
      if type == :fold
        case_map.fold([u], mode: :full, language:)
      else
        case_map.case_map(type, [u], language:)
      end
    restrict(to, code, u, code_of)
  end

  # Returns the codes of `to` (the mapping of `code`, whose Unicode code point
  # is `u`) in the charset, or nil if some is not in it. A code that maps to
  # itself stays itself, also when another code has the same Unicode code point.
  def restrict(to, code, u, code_of)
    return [code] if to == [u]

    codes = to.map { code_of[it] }
    codes.any?(&:nil?) ? nil : codes
  end
end
