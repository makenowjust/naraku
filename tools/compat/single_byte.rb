# frozen_string_literal: true

# The remaining single-byte encodings (ISO-8859-*, Windows-125*, KOI8-*, IBM*, mac*, TIS-620 and so on).
# The charsets, quirks and alignments of this family (see tools/compat_rules.rb
# for define_charset, quirk, quirk_charsets and alignment).
#
# - Each charset comes from its original table in
#   `tools/compat/mappings/single_byte/` (unicode.org, and ICU's IBM table for
#   IBM720; the README there has the sources). The codes 0x00..0x7F are ASCII
#   in every charset (sources-for-encodings-without-converters); a table that
#   says otherwise lists the codes in `ascii_overrides`.
# - Every byte is a valid code of the single-byte scheme, so `codes` are the
#   256 bytes, and a byte without a mapping has no property (Cn in the
#   consistent charset).
module CompatRules
  module_function

  SINGLE_BYTE_DIR = 'single_byte'

  # Reads a table of unicode.org (`0xXX<TAB>0xXXXX`, or a sequence
  # `0xXXXX+0xXXXX` as in Apple's THAI.TXT): `[unicode, sequences]` by byte.
  # A line without a mapping (e.g. `0x81 #UNDEFINED`) has no entry.
  def read_single_byte_table(file)
    unicode = {}
    sequences = {}
    File.foreach(File.join(MAPPINGS_DIR, SINGLE_BYTE_DIR, file)) do |line|
      next if line.start_with?('#')

      code, to = line.split
      next unless code&.start_with?('0x') && to&.match?(/\A0x\h+(\+0x\h+)*\z/)

      points = to.split('+').map(&:hex)
      points.size == 1 ? unicode[code.hex] = points[0] : sequences[code.hex] = points
    end
    [unicode, sequences]
  end

  # Reads a single-byte table of ICU (`<UXXXX> \xXX |n`): the round-trip
  # mappings (|0) and the ones only from bytes to Unicode (|3).
  def read_single_byte_ucm(file)
    File.foreach(File.join(MAPPINGS_DIR, SINGLE_BYTE_DIR, file)).filter_map do |line|
      next unless (m = line.match(/\A<U(\h+)>\s+\\x(\h\h)\s+\|([03])/))

      [m[2].hex, m[1].hex]
    end.to_h
  end

  # Defines the charset `name` of `encoding` from `file` (a unicode.org table,
  # or an ICU one for `.ucm`). The codes 0x00..0x7F are ASCII
  # (sources-for-encodings-without-converters); the table must agree, except
  # for `ascii_overrides` (code => the table's code point), which are
  # replaced by ASCII. `unassigned` are codes the table maps but the encoding
  # does not have (e.g. 0xA0 of TIS-620). `unconverted` are the codes that
  # Ruby's converter does not convert (code => reason of
  # unmappable-codes-by-reason). An alignment to nil makes a code unassigned.
  def define_single_byte_charset(name, encoding, file, ascii_overrides: {}, unassigned: [], unconverted: {})
    define_charset(name) do |charset_name|
      unicode, sequences = file.end_with?('.ucm') ? [read_single_byte_ucm(file), {}] : read_single_byte_table(file)
      (0x00..0x7F).each do |code|
        table = unicode[code]
        expected = ascii_overrides.fetch(code, code)
        raise "#{file}: 0x#{format('%02X', code)} is U+#{format('%04X', table)}, not ASCII" if table && table != expected

        unicode[code] = code
      end
      unassigned.each do |code|
        raise "#{file}: 0x#{format('%02X', code)} has no mapping" unless unicode.key?(code)

        unicode.delete(code)
      end
      unicode = unicode.sort.to_h
      align(charset_name, unicode, sequences)
      unicode.compact!
      Charset.new(name: charset_name, encoding:, codes: (0x00..0xFF).to_a, unicode:, sequences:, unconverted:, place: {})
    end
  end

  # name => [Ruby's encoding, table, options]
  SINGLE_BYTE_CHARSETS = {
    'iso_8859_2' => ['ISO-8859-2', '8859-2.TXT'],
    'iso_8859_3' => ['ISO-8859-3', '8859-3.TXT'],
    'iso_8859_4' => ['ISO-8859-4', '8859-4.TXT'],
    'iso_8859_5' => ['ISO-8859-5', '8859-5.TXT'],
    'iso_8859_6' => ['ISO-8859-6', '8859-6.TXT'],
    'iso_8859_7' => ['ISO-8859-7', '8859-7.TXT'],
    'iso_8859_8' => ['ISO-8859-8', '8859-8.TXT'],
    'iso_8859_9' => ['ISO-8859-9', '8859-9.TXT'],
    'iso_8859_10' => ['ISO-8859-10', '8859-10.TXT'],
    'iso_8859_11' => ['ISO-8859-11', '8859-11.TXT'],
    'iso_8859_13' => ['ISO-8859-13', '8859-13.TXT'],
    'iso_8859_14' => ['ISO-8859-14', '8859-14.TXT'],
    'iso_8859_15' => ['ISO-8859-15', '8859-15.TXT'],
    'iso_8859_16' => ['ISO-8859-16', '8859-16.TXT'],
    'windows_1250' => ['Windows-1250', 'CP1250.TXT'],
    'windows_1251' => ['Windows-1251', 'CP1251.TXT'],
    'windows_1252' => ['Windows-1252', 'CP1252.TXT'],
    'windows_1253' => ['Windows-1253', 'CP1253.TXT'],
    'windows_1254' => ['Windows-1254', 'CP1254.TXT'],
    'windows_1255' => ['Windows-1255', 'CP1255.TXT'],
    'windows_1256' => ['Windows-1256', 'CP1256.TXT'],
    'windows_1257' => ['Windows-1257', 'CP1257.TXT'],
    'windows_1258' => ['Windows-1258', 'CP1258.TXT'],
    'windows_874' => ['Windows-874', 'CP874.TXT'],
    'koi8_r' => ['KOI8-R', 'KOI8-R.TXT'],
    'koi8_u' => ['KOI8-U', 'KOI8-U.TXT'],
    # TIS 620-2533 assigns only the Thai characters 0xA1..0xFB: ISO-8859-11
    # adds the C1 controls and NO-BREAK SPACE (0xA0).
    'tis_620' => ['TIS-620', '8859-11.TXT', { unassigned: [*0x80..0xA0] }],
    'ibm437' => ['IBM437', 'CP437.TXT'],
    # IBM's table (CDRA) of code page 720, as distributed by ICU (unicode.org
    # has none). IBM's tables exchange the controls 0x1A, 0x1C and 0x7F.
    'ibm720' => ['IBM720', 'ibm-720_P100-1997.ucm', { ascii_overrides: { 0x1A => 0x1C, 0x1C => 0x7F, 0x7F => 0x1A } }],
    'ibm737' => ['IBM737', 'CP737.TXT'],
    'ibm775' => ['IBM775', 'CP775.TXT'],
    'cp850' => ['CP850', 'CP850.TXT'],
    'ibm852' => ['IBM852', 'CP852.TXT'],
    'cp852' => ['CP852', 'CP852.TXT'],
    'ibm855' => ['IBM855', 'CP855.TXT'],
    'cp855' => ['CP855', 'CP855.TXT'],
    'ibm857' => ['IBM857', 'CP857.TXT'],
    'ibm860' => ['IBM860', 'CP860.TXT'],
    'ibm861' => ['IBM861', 'CP861.TXT'],
    'ibm862' => ['IBM862', 'CP862.TXT'],
    'ibm863' => ['IBM863', 'CP863.TXT'],
    # CP864.TXT maps 0x25 to ARABIC PERCENT SIGN (U+066A).
    'ibm864' => ['IBM864', 'CP864.TXT', { ascii_overrides: { 0x25 => 0x066A } }],
    'ibm865' => ['IBM865', 'CP865.TXT'],
    'ibm866' => ['IBM866', 'CP866.TXT'],
    'ibm869' => ['IBM869', 'CP869.TXT'],
    'mac_cent_euro' => ['macCentEuro', 'APPLE-CENTEURO.TXT'],
    # Ruby's converters of the mac encodings do not have the Apple logo (U+F8FF
    # of the corporate use area) and the other characters of Apple's area.
    'mac_croatian' => ['macCroatian', 'APPLE-CROATIAN.TXT', { unconverted: { 0xD8 => 'missing-in-ruby-converter' } }],
    'mac_cyrillic' => ['macCyrillic', 'APPLE-CYRILLIC.TXT'],
    'mac_greek' => ['macGreek', 'APPLE-GREEK.TXT'],
    'mac_iceland' => ['macIceland', 'APPLE-ICELAND.TXT', { unconverted: { 0xF0 => 'missing-in-ruby-converter' } }],
    'mac_roman' => ['macRoman', 'APPLE-ROMAN.TXT', { unconverted: { 0xF0 => 'missing-in-ruby-converter' } }],
    'mac_romania' => ['macRomania', 'APPLE-ROMANIAN.TXT', { unconverted: { 0xF0 => 'missing-in-ruby-converter' } }],
    'mac_thai' => ['macThai', 'APPLE-THAI.TXT'],
    'mac_turkish' => ['macTurkish', 'APPLE-TURKISH.TXT',
                      { unconverted: { 0xF0 => 'missing-in-ruby-converter', 0xF5 => 'missing-in-ruby-converter' } }],
    # Apple merged Mac OS Ukrainian into Mac OS Cyrillic in Mac OS 9.0
    # (UKRAINE.TXT has no mappings and points to CYRILLIC.TXT).
    'mac_ukraine' => ['macUkraine', 'APPLE-CYRILLIC.TXT'],
  }.freeze

  # The alignments to Ruby's converters (match-ruby-converters-by-explicit-diffs).
  alignment(
    id: 'windows-1255-0xca-hebrew-point-holam-haser-for-vav', charset: 'windows_1255', code: 0xCA, from: nil, to: 0x05BA,
    reason: 'CP1255.TXT of unicode.org (1998) leaves 0xCA undefined; Microsoft later assigned HEBREW POINT HOLAM HASER ' \
            'FOR VAV there (WindowsBestFit/bestfit1255.txt of unicode.org has "0xca 0x05ba").',
    source: 'Ruby enc/trans/windows-1255-tbl.rb: ["CA",0x5BA].'
  )
  alignment(
    id: 'ibm864-0x9f-arabic-tail-fragment', charset: 'ibm864', code: 0x9F, from: nil, to: 0xFE73,
    reason: 'CP864.TXT of unicode.org leaves 0x9F undefined; Ruby\'s table (2024) follows IBM\'s CCSID 864.',
    source: 'Ruby enc/trans/ibm864-tbl.rb: ["9F",0xFE73].'
  )
  alignment(
    id: 'ibm864-0xa7-euro-sign', charset: 'ibm864', code: 0xA7, from: nil, to: 0x20AC,
    reason: 'CP864.TXT of unicode.org leaves 0xA7 undefined; IBM\'s CCSID 864 adds the euro sign there.',
    source: 'Ruby enc/trans/ibm864-tbl.rb: ["A7",0x20AC], # Euro sign from CCSID 864.'
  )
  # Ruby's converters of the mac encodings follow the versions of Apple's
  # tables before the changes recorded in their headers.
  {
    'mac_croatian' => 'maccroatian', 'mac_iceland' => 'maciceland', 'mac_roman' => 'macroman',
    'mac_romania' => 'macromania', 'mac_turkish' => 'macturkish'
  }.each do |name, ruby|
    alignment(
      id: "#{name.tr('_', '-')}-0xbd-ohm-sign", charset: name, code: 0xBD, from: 0x03A9, to: 0x2126,
      reason: 'Apple\'s table maps 0xBD to GREEK CAPITAL LETTER OMEGA since it changed it from OHM SIGN to its ' \
              'canonical decomposition (recorded in the header of the table); Ruby keeps OHM SIGN.',
      source: "Ruby enc/trans/#{ruby}-tbl.rb: [\"BD\",0x2126]."
    )
  end
  {
    'mac_croatian' => 'maccroatian', 'mac_iceland' => 'maciceland', 'mac_roman' => 'macroman', 'mac_romania' => 'macromania'
  }.each do |name, ruby|
    alignment(
      id: "#{name.tr('_', '-')}-0xdb-currency-sign", charset: name, code: 0xDB, from: 0x20AC, to: 0x00A4,
      reason: 'Apple changed 0xDB from CURRENCY SIGN to EURO SIGN for Mac OS 8.5 (recorded in the header of the ' \
              'table); Ruby keeps CURRENCY SIGN.',
      source: "Ruby enc/trans/#{ruby}-tbl.rb: [\"DB\",0xA4]."
    )
  end
  {
    0xAF => [0x0218, 0x015E], 0xBF => [0x0219, 0x015F], 0xDE => [0x021A, 0x0162], 0xDF => [0x021B, 0x0163]
  }.each do |code, (from, to)|
    alignment(
      id: format('mac-romania-0x%02x-cedilla', code), charset: 'mac_romania', code:, from:, to:,
      reason: 'Apple\'s table maps the S and T of Romanian to the letters with comma below (U+0218..U+021B, since ' \
              'Unicode 3.0; recorded in the header of the table); Ruby keeps the letters with cedilla of the first ' \
              'versions of the table.',
      source: format('Ruby enc/trans/macromania-tbl.rb: ["%02X",0x%X].', code, to)
    )
  end
  { 0xA2 => [0x0490, 0x00A2], 0xB6 => [0x0491, 0x2202], 0xFF => [0x20AC, 0x00A4] }.each do |code, (from, to)|
    alignment(
      id: format('mac-cyrillic-0x%02x-before-mac-os-9', code), charset: 'mac_cyrillic', code:, from:, to:,
      reason: 'Apple changed Mac OS Cyrillic for Mac OS 9.0 (0xA2, 0xB6 and 0xFF; recorded in the header of the ' \
              'table); Ruby keeps the earlier Cyrillic currency sign variant.',
      source: format('Ruby enc/trans/maccyrillic-tbl.rb: ["%02X",0x%X].', code, to)
    )
  end
  alignment(
    id: 'mac-ukraine-0xff-currency-sign', charset: 'mac_ukraine', code: 0xFF, from: 0x20AC, to: 0x00A4,
    reason: 'Apple merged Mac OS Ukrainian into Mac OS Cyrillic for Mac OS 9.0 and changed 0xFF to EURO SIGN ' \
            '(UKRAINE.TXT); Ruby keeps the CURRENCY SIGN of the Ukrainian currency sign variant.',
    source: 'Ruby enc/trans/macukraine-tbl.rb: ["FF",0xA4].'
  )
  { 0x9C => [0x20AC, 0x00AD], 0xFF => [0x00AD, nil] }.each do |code, (from, to)|
    alignment(
      id: format('mac-greek-0x%02x-before-mac-os-9-2-2', code), charset: 'mac_greek', code:, from:, to:,
      reason: 'Apple changed 0x9C from SOFT HYPHEN to EURO SIGN and 0xFF from undefined to SOFT HYPHEN for Mac OS ' \
              '9.2.2 (recorded in the header of the table); Ruby keeps the earlier version.',
      source: 'Ruby enc/trans/macgreek-tbl.rb: ["9C",0xAD], and no 0xFF.'
    )
  end
  alignment(
    id: 'mac-greek-0xaf-ano-teleia', charset: 'mac_greek', code: 0xAF, from: 0x00B7, to: 0x0387,
    reason: 'Apple\'s table maps 0xAF to MIDDLE DOT, the canonical decomposition of GREEK ANO TELEIA (recorded in ' \
            'the header of the table); Ruby keeps GREEK ANO TELEIA.',
    source: 'Ruby enc/trans/macgreek-tbl.rb: ["AF",0x387].'
  )

  SINGLE_BYTE_CHARSETS.each do |name, (encoding, file, options)|
    define_single_byte_charset(name, encoding, file, **(options || {}))
  end

  # GB1988 (the Chinese ISO 646) defines only 7 bits, and its 0x24 (¥) and
  # 0x7E (‾) are ASCII in Ruby (sources-for-encodings-without-converters): the
  # charset is ASCII, and the bytes 0x80..0xFF are unassigned.
  define_charset('gb1988') do |name|
    Charset.new(name:, encoding: 'GB1988', codes: (0x00..0xFF).to_a, unicode: (0x00..0x7F).to_h { [it, it] }, place: {})
  end

  # The quirks of the compat charsets of the single-byte encodings: Onigmo's
  # hand-written tables (enc/iso_8859_*.c, enc/windows_125*.c, enc/koi8_*.c)
  # where they differ from the correct data and answer consistently
  # (compat-and-consistent-charsets). The fixes of behavior-changes.md are not
  # quirks: windows-1252-1250-times-divide-fold,
  # windows-1252-macron-inverted-question-fold, iso-8859-16-euro-quote-fold,
  # windows-1253-pilcrow-alpha-tonos-fold, greek-final-sigma-fold,
  # windows-125x-c1-area-printable and windows-1256-1255-874-own-tables.
  #
  # Windows-1255, Windows-1256 and Windows-874 are replicas of ISO-8859-8,
  # ISO-8859-6 and ISO-8859-11 in Ruby, with the tables of those
  # (windows-1256-1255-874-own-tables). Their own compat charsets are the
  # correct data with the quirks of the borrowed table that are about the same
  # characters (e.g. SOFT HYPHEN is punct in both); the characters that the
  # borrowed table does not have get their correct properties.

  # The compat charsets of this family (the encodings defined by Onigmo's own tables).
  SINGLE_BYTE_COMPAT_CHARSETS = %w[
    iso_8859_2 iso_8859_3 iso_8859_4 iso_8859_5 iso_8859_6 iso_8859_7 iso_8859_8 iso_8859_9 iso_8859_10
    iso_8859_11 iso_8859_13 iso_8859_14 iso_8859_15 iso_8859_16 koi8_r koi8_u windows_1250 windows_1251
    windows_1252 windows_1253 windows_1254 windows_1255 windows_1256 windows_1257 windows_874
  ].freeze

  ISO_8859_COMPAT_CHARSETS = SINGLE_BYTE_COMPAT_CHARSETS.grep(/\Aiso_8859_/).freeze

  # The codes of the charset whose characters are in `points` (Unicode code points).
  def single_byte_codes_of(cs, points) = cs.codes.select { points.include?(cs.unicode[it]) }

  # Removes `codes` from every property.
  def single_byte_no_property(members, codes) = members.each_key { members[it] -= codes }

  quirk_charsets('punct-property-is-posix-punct', SINGLE_BYTE_COMPAT_CHARSETS)

  quirk(
    id: 'single-byte-other-number-word',
    charsets: %w[iso_8859_3 iso_8859_7 iso_8859_8 iso_8859_9 iso_8859_13 iso_8859_15 koi8_r koi8_u windows_1252
                 windows_1253 windows_1254 windows_1255 windows_1257],
    rule: 'The characters of General_Category=No (the superscripts ¹²³ and the fractions ¼½¾) are `[[:word:]]`.',
    meaning: 'Onigmo\'s hand-written tables mark them as word characters (as iso-8859-1-superscript-fraction-word). ' \
             'In Unicode, `\w` does not contain No.',
    source: 'The ctype tables (EncISO_8859_*_CtypeTable, EncCP125*_CtypeTable, EncKOI8_*_CtypeTable) of ' \
            'enc/iso_8859_{3,7,8,9,13,15}.c, koi8_r.c, koi8_u.c and windows_125{2,3,4,7}.c; Windows-1255 has the ' \
            'table of enc/iso_8859_8.c.',
    props: lambda { |cs, members, by_const|
      other_number = by_const.fetch('GENERAL_CATEGORY_OTHER_NUMBER').range_set
      members['WORD'] |= cs.codes.select { (u = cs.unicode[it]) && other_number.include?(u) }
    }
  )

  quirk(
    id: 'single-byte-soft-hyphen-punct',
    charsets: ISO_8859_COMPAT_CHARSETS - %w[iso_8859_11] +
              %w[windows_1250 windows_1251 windows_1252 windows_1253 windows_1254 windows_1255 windows_1256 windows_1257],
    rule: 'SOFT HYPHEN (U+00AD) is `[[:punct:]]`.',
    meaning: 'Onigmo\'s hand-written tables (as iso-8859-1-soft-hyphen-section-pilcrow-punct). In Unicode, SOFT HYPHEN is Cf.',
    source: 'The ctype tables of enc/iso_8859_*.c and enc/windows_125*.c (0x4008 bits with ONIGENC_CTYPE_PUNCT at ' \
            '0xAD); Windows-1255 and Windows-1256 have the tables of enc/iso_8859_8.c and iso_8859_6.c.',
    props: ->(cs, members, _by_const) { members['XPOSIXPUNCT'] |= single_byte_codes_of(cs, [0xAD]) }
  )

  quirk(
    id: 'single-byte-section-pilcrow-not-punct',
    charsets: ISO_8859_COMPAT_CHARSETS - %w[iso_8859_6 iso_8859_11] +
              %w[windows_1250 windows_1252 windows_1253 windows_1254 windows_1255 windows_1257],
    rule: '§ (U+00A7) and ¶ (U+00B6) are not `[[:punct:]]`.',
    meaning: 'Onigmo\'s hand-written tables (as iso-8859-1-soft-hyphen-section-pilcrow-punct). In Unicode, § and ¶ are Po.',
    source: 'The ctype tables of enc/iso_8859_*.c and enc/windows_125{0,2,3,4,7}.c; Windows-1255 has the table ' \
            'of enc/iso_8859_8.c.',
    props: ->(cs, members, _by_const) { members['XPOSIXPUNCT'] -= single_byte_codes_of(cs, [0xA7, 0xB6]) }
  )

  quirk(
    id: 'iso-8859-nel-not-space',
    charsets: ISO_8859_COMPAT_CHARSETS.dup,
    rule: 'NEXT LINE (0x85) is not `[[:space:]]`.',
    meaning: 'Onigmo\'s hand-written tables (as iso-8859-1-nel-not-space). In Unicode, U+0085 is White_Space.',
    source: 'The ctype tables of enc/iso_8859_*.c (0x0008 at 0x85: only ONIGENC_CTYPE_CNTRL).',
    props: ->(_cs, members, _by_const) { members['SPACE'] -= [0x85] }
  )

  quirk(
    id: 'turkish-dotted-capital-i-folds-to-i',
    charsets: %w[iso_8859_3 iso_8859_9 windows_1254],
    rule: 'İ (U+0130) folds to i (U+0069) in the case folding of regular expressions, without the Turkic option.',
    meaning: 'Onigmo folds by the lowercase table, which maps İ to i (the simple lowercase mapping). In Unicode, İ ' \
             'has no default simple case folding (only the Turkic one to i, and the full one to "i̇", whose U+0307 ' \
             'is not in the charset).',
    source: 'enc/iso_8859_3.c, iso_8859_9.c, windows_1254.c: mbc_case_fold uses the ToLowerCaseTable, which maps ' \
            'I_WITH_DOT_ABOVE (0xA9, 0xDD, 0xDD) to \'i\'.',
    folds: lambda { |cs, folds|
      code = single_byte_codes_of(cs, [0x130]).first
      folds.reject { it.code == code } + [CompatCharset::Fold.new(code:, to: [0x69], full_only: false)]
    }
  )

  quirk(
    id: 'koi8-string-case-map-ascii-only',
    charsets: %w[koi8_r koi8_u],
    rule: 'The case mapping of strings (`String#upcase` and so on) changes only ASCII; the case folding of regular ' \
          'expressions folds the Cyrillic letters too.',
    meaning: 'Onigmo\'s KOI8-R and KOI8-U have no case mapping beyond ASCII.',
    source: 'enc/koi8_r.c, koi8_u.c: case_map is onigenc_single_byte_ascii_only_case_map (mbc_case_fold uses ' \
            'the ToLowerCaseTable).',
    ascii_only_case_map: true
  )

  quirk(
    id: 'thai-characters-alpha-word',
    charsets: %w[iso_8859_11 windows_874],
    rule: 'Every Thai character (0xA1..0xFB: the letters, the vowels and tone marks, ฿, ๏, the Thai digits, ๚ and ' \
          '๛) is `[[:alpha:]]`, `[[:alnum:]]` and `[[:word:]]`, and none is `[[:digit:]]` or `[[:punct:]]`.',
    meaning: 'Onigmo\'s hand-written table of ISO-8859-11 marks all of them as letters. In Unicode, the tone marks ' \
             '(U+0E47..U+0E4E) are Mn without Alphabetic, ฿ is Sc, ๏ ๚ ๛ are Po and the Thai digits are Nd.',
    source: 'enc/iso_8859_11.c: EncISO_8859_11_CtypeTable (0x30a2 for 0xA1..0xFB); Windows-874 has this table.',
    props: lambda { |cs, members, _by_const|
      thai = cs.codes.select { (u = cs.unicode[it]) && u.between?(0x0E01, 0x0E5B) }
      %w[ALPHA ALNUM WORD].each { members[it] |= thai }
      %w[DIGIT XPOSIXPUNCT].each { members[it] -= thai }
    }
  )

  quirk(
    id: 'iso-8859-2-4-caron-not-alpha',
    charsets: %w[iso_8859_2 iso_8859_4],
    rule: 'CARON (U+02C7, 0xB7) is not `[[:alpha:]]`, `[[:alnum:]]` or `[[:word:]]`.',
    meaning: 'Onigmo\'s hand-written tables treat it as a symbol. In Unicode, U+02C7 is Lm (MODIFIER LETTER CARON).',
    source: 'enc/iso_8859_2.c, iso_8859_4.c: the ctype tables (0x00a0 at 0xB7: graph and print only).',
    props: lambda { |cs, members, _by_const|
      %w[ALPHA ALNUM WORD LOWER].each { members[it] -= single_byte_codes_of(cs, [0x2C7]) }
    }
  )

  quirk(
    id: 'iso-8859-3-one-half-punct',
    charsets: %w[iso_8859_3],
    rule: '½ (0xBD) is `[[:punct:]]` (and `[[:word:]]` by single-byte-other-number-word).',
    meaning: 'Onigmo\'s hand-written table. In Unicode, ½ is No.',
    source: 'enc/iso_8859_3.c: EncISO_8859_3_CtypeTable (0x01a0 at 0xBD).',
    props: ->(_cs, members, _by_const) { members['XPOSIXPUNCT'] |= [0xBD] }
  )

  quirk(
    id: 'iso-8859-7-2003-additions-no-property',
    charsets: %w[iso_8859_7],
    rule: '€ (0xA4), ₯ (0xA5) and ͺ (0xAA) have no property.',
    meaning: 'Onigmo\'s table follows ISO/IEC 8859-7:1987, where these bytes are unassigned; ISO/IEC 8859-7:2003 ' \
             '(and the table of unicode.org and Ruby\'s converter) adds them.',
    source: 'enc/iso_8859_7.c: EncISO_8859_7_CtypeTable (0 at 0xA4, 0xA5 and 0xAA).',
    props: ->(_cs, members, _by_const) { single_byte_no_property(members, [0xA4, 0xA5, 0xAA]) }
  )

  quirk(
    id: 'iso-8859-8-directional-marks-no-property',
    charsets: %w[iso_8859_8 windows_1255],
    rule: 'LEFT-TO-RIGHT MARK and RIGHT-TO-LEFT MARK (0xFD, 0xFE) have no property.',
    meaning: 'Onigmo\'s table follows ISO-8859-8 before the 1999 edition, where these bytes are unassigned.',
    source: 'enc/iso_8859_8.c: EncISO_8859_8_CtypeTable (0 at 0xFD, 0xFE); Windows-1255 has this table.',
    props: ->(_cs, members, _by_const) { single_byte_no_property(members, [0xFD, 0xFE]) }
  )

  quirk(
    id: 'windows-1250-bytes-as-windows-1252',
    charsets: %w[windows_1250],
    rule: 'Some bytes have the properties of the characters of Windows-1252 there in Onigmo\'s Windows-1252 table: ' \
          'ˇ (0xA1, as ¡) is `[[:punct:]]` and not alpha; ˛ (0xB2, as ²) and ˝ (0xBD, as ½) are `[[:word:]]`; the ' \
          'unassigned 0x83, 0x88 and 0x98 (as ƒ ˆ ˜) are `[[:cntrl:]]`.',
    meaning: 'Onigmo\'s table of Windows-1250 keeps the bits of Windows-1252 at these bytes.',
    source: 'enc/windows_1250.c: EncCP1250_CtypeTable (0x01a0 at 0xA1, 0x10a0 at 0xB2 and 0xBD, 0x0008 at 0x83, ' \
            '0x88, 0x98).',
    props: lambda { |_cs, members, _by_const|
      %w[ALPHA ALNUM WORD LOWER].each { members[it] -= [0xA1] }
      members['XPOSIXPUNCT'] |= [0xA1]
      members['WORD'] |= [0xB2, 0xBD]
      members['CNTRL'] |= [0x83, 0x88, 0x98]
    }
  )

  quirk(
    id: 'windows-1251-latin-1-symbols-punct',
    charsets: %w[windows_1251],
    rule: '¤ ¦ © ¬ ® ° ± µ (0xA4, 0xA6, 0xA9, 0xAC, 0xAE, 0xB0, 0xB1, 0xB5) are `[[:punct:]]`.',
    meaning: 'Onigmo\'s hand-written table. In Unicode, they are symbols (Sc, So, Sm) and µ is Ll.',
    source: 'enc/windows_1251.c: EncCP1251_CtypeTable.',
    props: ->(_cs, members, _by_const) { members['XPOSIXPUNCT'] |= [0xA4, 0xA6, 0xA9, 0xAC, 0xAE, 0xB0, 0xB1, 0xB5] }
  )

  quirk(
    id: 'windows-1251-euro-trade-mark-numero-no-property',
    charsets: %w[windows_1251],
    rule: '€ (0x88), ™ (0x99) and № (0xB9) have no property.',
    meaning: 'Onigmo\'s hand-written table. In Unicode, they are symbols (graph and print).',
    source: 'enc/windows_1251.c: EncCP1251_CtypeTable (0 at 0x88, 0x99 and 0xB9).',
    props: ->(_cs, members, _by_const) { single_byte_no_property(members, [0x88, 0x99, 0xB9]) }
  )

  quirk(
    id: 'windows-1251-nbsp-not-blank',
    charsets: %w[windows_1251],
    rule: 'NO-BREAK SPACE (0xA0) is not `[[:blank:]]` (it is `[[:space:]]`).',
    meaning: 'Onigmo\'s hand-written table. In Unicode, U+00A0 is Zs, which is blank.',
    source: 'enc/windows_1251.c: EncCP1251_CtypeTable (0x0284 at 0xA0).',
    props: ->(_cs, members, _by_const) { members['BLANK'] -= [0xA0] }
  )

  quirk(
    id: 'windows-125x-unassigned-c1-cntrl',
    charsets: %w[windows_1251 windows_1253 windows_1254 windows_1255 windows_1257 windows_874],
    rule: 'Some unassigned bytes of 0x80..0x9F are `[[:cntrl:]]`: 0x98 of Windows-1251; 0x81 0x88 0x8A 0x8C..0x90 ' \
          '0x98 0x9A 0x9C..0x9F of Windows-1253; 0x8D..0x90 0x9D 0x9E of Windows-1254; 0x81 0x83 0x88 0x8A 0x8C 0x90 ' \
          '0x98 0x9A 0x9C 0x9F of Windows-1257; all of Windows-1255 and Windows-874.',
    meaning: 'Onigmo\'s tables mark these bytes as the C1 controls of ISO-8859. The fix windows-125x-c1-area-printable ' \
             '(and windows-1256-1255-874-own-tables) gives the assigned characters there their properties; the ' \
             'unassigned bytes stay as they are.',
    source: 'enc/windows_1251.c, windows_1253.c, windows_1254.c, windows_1257.c: the ctype tables (0x0008); ' \
            'Windows-1255 and Windows-874 have the tables of enc/iso_8859_8.c and iso_8859_11.c.',
    props: lambda { |cs, members, _by_const|
      members['CNTRL'] |= {
        'windows_1251' => [0x98],
        'windows_1253' => [0x81, 0x88, 0x8A, *0x8C..0x90, 0x98, 0x9A, *0x9C..0x9F],
        'windows_1254' => [*0x8D..0x90, 0x9D, 0x9E],
        'windows_1257' => [0x81, 0x83, 0x88, 0x8A, 0x8C, 0x90, 0x98, 0x9A, 0x9C, 0x9F],
      }.fetch(cs.name) { (0x80..0x9F).reject { cs.unicode.key?(it) } }
    }
  )

  quirk(
    id: 'windows-1253-bytes-as-iso-8859-7',
    charsets: %w[windows_1253],
    rule: 'Some bytes have the properties of the characters of ISO-8859-7 there: ΅ (0xA1, as ‘) is `[[:punct:]]`; ' \
          '¤ ¥ ® (0xA4, 0xA5, 0xAE, unassigned in ISO-8859-7:1987) have no property; ¶ (0xB6, as Ά) is ' \
          '`[[:alpha:]]`, `[[:upper:]]`, `[[:alnum:]]` and `[[:word:]]`.',
    meaning: 'Onigmo\'s table of Windows-1253 keeps the bits of ISO-8859-7 at these bytes (the case folding of ¶ ' \
             'as Ά is fixed: windows-1253-pilcrow-alpha-tonos-fold).',
    source: 'enc/windows_1253.c: EncCP1253_CtypeTable.',
    props: lambda { |_cs, members, _by_const|
      members['XPOSIXPUNCT'] |= [0xA1]
      single_byte_no_property(members, [0xA4, 0xA5, 0xAE])
      %w[ALPHA UPPER ALNUM WORD].each { members[it] |= [0xB6] }
    }
  )

  quirk(
    id: 'windows-1257-bytes-as-iso-8859-13',
    charsets: %w[windows_1257],
    rule: 'Some bytes have the properties of the characters of ISO-8859-13 there: the unassigned 0xA1 and 0xA5 (as ” ' \
          'and „) are `[[:graph:]]`, `[[:print:]]` and `[[:punct:]]`; ´ (0xB4, as “) and ˙ (0xFF, as ’) are ' \
          '`[[:punct:]]`.',
    meaning: 'Onigmo\'s table of Windows-1257 keeps the bits of ISO-8859-13 at these bytes.',
    source: 'enc/windows_1257.c: EncCP1257_CtypeTable (0x01a0 at 0xA1, 0xA5, 0xB4 and 0xFF).',
    props: lambda { |_cs, members, _by_const|
      %w[GRAPH PRINT XPOSIXPUNCT].each { members[it] |= [0xA1, 0xA5] }
      members['XPOSIXPUNCT'] |= [0xB4, 0xFF]
    }
  )
end
