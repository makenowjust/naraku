# frozen_string_literal: true

# The compat and consistent charsets of the Japanese encodings: Shift_JIS,
# EUC-JP, Windows-31J and their replicas (eucJP-ms, CP51932, EUC-JIS-2004),
# Shift_JIS-2004, and the Shift_JIS of the mobile carriers
# (`tools/lib/compat/japanese_carriers.rb`).
module CompatRules
  module_function

  JIS_PROPS = [
    %w[SCRIPT_LATIN Latin], %w[SCRIPT_GREEK Greek], %w[SCRIPT_CYRILLIC Cyrillic],
    %w[SCRIPT_HIRAGANA Hiragana], %w[SCRIPT_KATAKANA Katakana], %w[SCRIPT_HAN Han]
  ].freeze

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

  # The codes of the multibyte characters of the EUC-JP structure (SS2, the
  # double-byte ones and SS3).
  EUC_JP_TRAIL = (0xA1..0xFE).to_a.freeze
  EUC_JP_CODES = (EUC_JP_TRAIL.map { 0x8E00 | it } + EUC_JP_TRAIL.product(EUC_JP_TRAIL).map { |a, b| (a << 8) | b } +
                  EUC_JP_TRAIL.product(EUC_JP_TRAIL).map { |a, b| 0x8F0000 | (a << 8) | b }).freeze
  # The double-byte codes of the Shift_JIS structure.
  SHIFT_JIS_DOUBLE_CODES =
    [*0x81..0x9F, *0xE0..0xFC].product([*0x40..0x7E, *0x80..0xFC]).map { |l, t| (l << 8) | t }.freeze

  # The areas of Microsoft's code page 932 (Windows-31J), the slots of its
  # charset (the case mapping maps to a code in the slot of the original
  # code): JIS X 0208 (rows 1..8 and 16..84), the NEC
  # special characters (row 13), the NEC-selected IBM extensions (rows
  # 89..92), the user-defined area (rows 95..114) and the IBM extensions (rows
  # 115..119), as Ruby's conversion tables divide CP932 (enc/trans/JIS/
  # JISX0208@MS, JISX0208VDC@NEC, CP/CP932VDC@NEC_IBM, CP/CP932UDA and
  # CP/CP932VDC@IBM).
  CP932_AREAS = {
    'JIS X 0208' => [0x8140..0x84FC, 0x889F..0xEAFC],
    'NEC special characters' => [0x8740..0x879E],
    'NEC-selected IBM extensions' => [0xED40..0xEEFC],
    'user-defined area' => [0xF040..0xF9FC],
    'IBM extensions' => [0xFA40..0xFCFC],
  }.freeze

  # The slots of CP932 in the order that encoding chooses among the codes of a
  # character: `names` in order.
  def cp932_slots(*names) = names.map { [it, CP932_AREAS.fetch(it)] }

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

  # jis-script-properties-by-jisx0208-rows: restricts the six JIS properties
  # to the rows of JIS X 0208 (and Han of JIS X 0212 and of the extensions of
  # Windows-31J).
  def jis_script_properties(cs, members)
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

  define_charset('shift_jis', props: JIS_PROPS) do |name|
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
  end

  define_charset('windows_31j', props: JIS_PROPS) do |name|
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
    # The order of Ruby's converter from UTF-8 (enc/trans/japanese_sjis.trans:
    # JISX0208:MS, JISX0208VDC:NEC, CP932VDC:IBM, CP932VDC:NEC_IBM, CP932UDA).
    slots = cp932_slots('JIS X 0208', 'NEC special characters', 'IBM extensions', 'NEC-selected IBM extensions',
                        'user-defined area')
    Charset.new(name:, encoding: 'Windows-31J', codes:, unicode:, place:, slots:)
  end

  define_charset('sjis_docomo', 'sjis_kddi', 'sjis_softbank') do |name|
    carrier_charset(name, charset('windows_31j'))
  end

  define_charset('utf8_docomo', 'utf8_kddi', 'utf8_softbank') { |name| utf8_carrier_charset(name) }

  define_charset('eucjp_ms') do |name|
    # eucJP-ms of TOG/JVC CDE/Motif Technical WG ("Microsoft Windows 3.51
    # style"): the tables eucJP-0201A, -0208M, -0212M, -13th, -udc and -ibmext.
    unicode = {}
    (0x00..0x7F).each { unicode[it] = it }
    %w[eucJP-0201A eucJP-0208M eucJP-0212M eucJP-13th eucJP-udc eucJP-ibmext].each do |table|
      read_mapping("eucjp-ms/#{table}.txt", 2).each { |code, u| unicode[code] = u }
    end
    align(name, unicode)
    codes = (unicode.keys + EUC_JP_CODES).uniq.sort
    # The areas of the tables of eucJP-ms (JIS X 0208 with the NEC special
    # characters of row 13 and the user-defined area of rows 85..94; JIS X 0212
    # with the IBM extensions of rows 83..84 and the user-defined area of rows
    # 85..94 after SS3), in the order of Ruby's converter from UTF-8
    # (enc/trans/japanese_euc.trans: JISX0208:MS, JISX0208VDC:NEC, JISX0208UDC,
    # then JISX0212VDC:IBM, JISX0212UDC, JISX0212:MS).
    slots = [['JIS X 0208', [0xA1A1..0xACFE, 0xAEA1..0xF4FE]], ['NEC special characters', [0xADA1..0xADFE]],
             ['user-defined area', [0xF5A1..0xFEFE]], ['IBM extensions', [0x8FF3A1..0x8FF4FE]],
             ['user-defined area (SS3)', [0x8FF5A1..0x8FFEFE]], ['JIS X 0212', [0x8FA1A1..0x8FF2FE]]]
    Charset.new(name:, encoding: 'eucJP-ms', codes:, unicode:, place: {}, slots:)
  end

  define_charset('cp51932') do |name|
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
  end

  define_charset('shift_jis_2004', 'euc_jis_2004') do |name|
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
  end

  define_charset('euc_jp', props: JIS_PROPS) do |name|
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
  end

  quirk(
    id: 'shift-jis-multibyte-word-graph-print-only',
    charsets: %w[shift_jis windows_31j],
    rule: 'Every non-ASCII character (the single-byte katakana 0xA1..0xDF and every double-byte character, ' \
          'including the ones without a Unicode mapping) is `[[:word:]]`, `[[:graph:]]` and `[[:print:]]`, ' \
          'and has no other POSIX class (alpha, alnum, digit, upper, lower, punct, space, blank, xdigit, cntrl, ascii).',
    meaning: 'Onigmo does not know the characters of Shift_JIS; it decides the POSIX classes of non-ASCII by the byte length only.',
    source: 'enc/shift_jis.h: is_code_ctype returns TRUE for word, graph and print (CTYPE_IS_WORD_GRAPH_PRINT) ' \
            'and FALSE for the others when code >= 128.',
    props: lambda { |cs, members, _by_const|
      non_ascii = cs.codes.select { it >= 0x80 }
      %w[WORD GRAPH PRINT].each { members[it] |= non_ascii }
      %w[ALPHA ALNUM DIGIT UPPER LOWER XPOSIXPUNCT PUNCT SPACE BLANK XDIGIT CNTRL ASCII].each { members[it] -= non_ascii }
    }
  )

  quirk(
    id: 'jis-script-properties-by-jisx0208-rows',
    charsets: %w[shift_jis euc_jp windows_31j],
    rule: 'The six JIS properties are the Unicode Script restricted to rows of JIS X 0208: ' \
          'Hiragana to row 4; Katakana to row 5 (and the single-byte katakana); Han to rows 16..84 and 1-24 (仝); ' \
          'Latin to ASCII and row 3; Greek to row 6; Cyrillic to row 7. ' \
          'So the symbols of rows 1 and 2 (ゝゞヽヾ々〆〇Å etc.) are not in them, except 仝.',
    meaning: 'Onigmo has hand-written ranges of these properties for the kana, kanji, and letter rows of JIS X 0208.',
    source: 'enc/shift_jis.h: CR_Hiragana, CR_Katakana, CR_Han, CR_Latin, CR_Greek, CR_Cyrillic ' \
            '(CR_Han starts at 0x8157, which is 1-24).',
    props: ->(cs, members, _by_const) { jis_script_properties(cs, members) }
  )

  quirk(
    id: 'shift-jis-string-case-map-ascii-only',
    charsets: %w[shift_jis windows_31j],
    rule: 'The case mapping of strings (String#upcase and so on) changes only ASCII characters. ' \
          '(The case folding of regular expressions is the correct data: full-width letters, Greek and Cyrillic fold.)',
    meaning: 'Onigmo\'s Shift_JIS has the case folding tables for `/i`, but its case mapping is ASCII-only.',
    source: 'enc/shift_jis.c: the case_map of the encoding is onigenc_ascii_only_case_map.',
    ascii_only_case_map: true
  )

  quirk(
    id: 'euc-jp-multibyte-word-graph-print-only',
    charsets: %w[euc_jp],
    rule: 'Every non-ASCII character (SS2, double-byte and SS3 characters, including the ones without a Unicode ' \
          'mapping) is `[[:word:]]`, `[[:graph:]]` and `[[:print:]]`, and has no other POSIX class.',
    meaning: 'As shift-jis-multibyte-word-graph-print-only: Onigmo decides the POSIX classes of non-ASCII by the byte length only.',
    source: 'enc/euc_jp.c: is_code_ctype returns TRUE for word, graph and print (CTYPE_IS_WORD_GRAPH_PRINT) ' \
            'when code_to_mbclen(code) > 1.',
    props: lambda { |cs, members, _by_const|
      non_ascii = cs.codes.select { it >= 0x80 }
      %w[WORD GRAPH PRINT].each { members[it] |= non_ascii }
      %w[ALPHA ALNUM DIGIT UPPER LOWER XPOSIXPUNCT PUNCT SPACE BLANK XDIGIT CNTRL ASCII].each { members[it] -= non_ascii }
    }
  )

  quirk(
    id: 'euc-jp-string-case-map-ascii-only',
    charsets: %w[euc_jp],
    rule: 'The case mapping of strings changes only ASCII characters.',
    meaning: 'As shift-jis-string-case-map-ascii-only.',
    source: 'enc/euc_jp.c: the case_map of the encoding is onigenc_ascii_only_case_map.',
    ascii_only_case_map: true
  )

  quirk(
    id: 'euc-jp-case-fold-jisx0208-only',
    charsets: %w[euc_jp],
    rule: 'The case folding of regular expressions is only among ASCII and JIS X 0208 (the codes up to 0xFFFF): ' \
          'the characters of JIS X 0212 (after 0x8F, e.g. the Latin letters with diacritics and the Greek letters ' \
          'with tonos) do not fold, and Å of JIS X 0208 (0xA2F2) does not fold to å of JIS X 0212.',
    meaning: 'Onigmo\'s EUC-JP has hand-written case folding of the full-width Latin, Greek and Cyrillic rows of ' \
             'JIS X 0208 only.',
    source: 'enc/euc_jp.c: CaseFoldMap and get_lower_case / get_upper_case (rows 3, 6 and 7 of JIS X 0208).',
    folds: ->(_cs, folds) { folds.select { |fold| fold.code <= 0xFFFF && fold.to.all? { it <= 0xFFFF } } }
  )

  quirk(
    id: 'windows-31j-case-fold-jisx0208-only',
    charsets: %w[windows_31j],
    rule: 'The case folding of regular expressions is only among ASCII and the rows of JIS X 0208: the Roman ' \
          'numerals of the NEC special characters (row 13) and of the IBM extensions do not fold.',
    meaning: 'Onigmo\'s Windows-31J shares the hand-written case folding of Shift_JIS (rows 3, 6 and 7).',
    source: 'enc/shift_jis.h (with ENC_CP932, enc/windows_31j.c): CaseFoldMap and get_lower_case / get_upper_case.',
    folds: ->(cs, folds) { folds.select { |fold| [fold.code, *fold.to].all? { jisx0208_or_ascii?(cs, it) } } }
  )

  quirk_charsets('punct-property-is-posix-punct', %w[shift_jis euc_jp windows_31j])

  alignment(
    id: 'shift-jis-0x815c-em-dash', charset: 'shift_jis', code: 0x815C, from: 0x2015, to: 0x2014,
    reason: 'JIS X 0208 1-29 (the dash) is HORIZONTAL BAR in JIS0208.TXT, but EM DASH in Ruby. ' \
            'Ruby maps both U+2014 and U+2015 back to 1-29, so the round trip is kept.',
    source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x213D = 0x2014" ' \
            '(the Shift_JIS converter, enc/trans/japanese_sjis.trans, decodes with JISX0208:1990/UCS).'
  )

  alignment(
    id: 'shift-jis-0x815f-fullwidth-reverse-solidus', charset: 'shift_jis', code: 0x815F, from: 0x005C, to: 0xFF3C,
    reason: 'JIS X 0208 1-32 (the reverse solidus) is U+005C in JIS0208.TXT, which collides with ASCII 0x5C ' \
            '(0x00..0x7F are ASCII in Naraku and Ruby). Ruby maps it to FULLWIDTH REVERSE SOLIDUS.',
    source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x2140 = 0xFF3C".'
  )

  alignment(
    id: 'euc-jp-0xa1bd-em-dash', charset: 'euc_jp', code: 0xA1BD, from: 0x2015, to: 0x2014,
    reason: 'The same as shift-jis-0x815c-em-dash (JIS X 0208 1-29).',
    source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x213D = 0x2014" ' \
            '(the EUC-JP converter, enc/trans/japanese_euc.trans, decodes with JISX0208:1990/UCS).'
  )

  alignment(
    id: 'euc-jp-0xa1c0-fullwidth-reverse-solidus', charset: 'euc_jp', code: 0xA1C0, from: 0x005C, to: 0xFF3C,
    reason: 'The same as shift-jis-0x815f-fullwidth-reverse-solidus (JIS X 0208 1-32).',
    source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x2140 = 0xFF3C".'
  )

  alignment(
    id: 'jis-x0213-1-17-fullwidth-macron', charset: 'euc_jis_2004', code: 0xA1B1, from: 0x203E, to: 0xFFE3,
    reason: 'JIS X 0213 1-17 is OVERLINE in the EUC-JIS-2004 table of x0213.org, but FULLWIDTH MACRON in Ruby (as JIS ' \
            'X 0208 in Ruby) and in the Shift_JIS-2004 table of x0213.org.',
    source: 'Ruby enc/trans/JIS/JISX0213-1%UCS@BMP.src: "0x2131 = 0xFFE3".'
  )

  alignment(
    id: 'jis-x0213-1-79-fullwidth-yen', charset: 'euc_jis_2004', code: 0xA1EF, from: 0x00A5, to: 0xFFE5,
    reason: 'JIS X 0213 1-79 is YEN SIGN in the EUC-JIS-2004 table of x0213.org, but FULLWIDTH YEN SIGN in Ruby (as ' \
            'JIS X 0208 in Ruby) and in the Shift_JIS-2004 table of x0213.org.',
    source: 'Ruby enc/trans/JIS/JISX0213-1%UCS@BMP.src: "0x216F = 0xFFE5".'
  )
end
