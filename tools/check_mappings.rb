# frozen_string_literal: true

# Checks the mappings "code -> Unicode" of the compat charsets (the original
# tables with the alignments, `tools/lib/compat_rules.rb`) against Ruby's
# converters (`String#encode` to UTF-8).
#
# The converters stay in Ruby outside Naraku, so this is the only comparison
# with Ruby (the tests compare only with expected results written in them).
# It is a check task, not a unit test, and it compares only the mappings, not the properties, the case folding or the case
# mapping. It does not use the features Naraku replaces: the input bytes are
# built from integers, and the output bytes are read with `unpack('U*')`.
#
# Usage (with Ruby VERSION):
#
#   ruby tools/check_mappings.rb VERSION

require_relative 'lib/compat_rules'

version = ARGV[0] or abort 'usage: check_mappings.rb VERSION'
abort "the mappings are checked against Ruby #{version} (this is #{RUBY_VERSION})" unless version == RUBY_VERSION

ENCODINGS = {
  'ascii' => 'US-ASCII',
  'iso_8859_1' => 'ISO-8859-1',
  # ---- Japanese
  'shift_jis' => 'Shift_JIS',
  'euc_jp' => 'EUC-JP',
  'windows_31j' => 'Windows-31J',
  'cp51932' => 'CP51932',
  'eucjp_ms' => 'eucJP-ms',
  'euc_jis_2004' => 'EUC-JIS-2004',
  'sjis_docomo' => 'SJIS-DoCoMo',
  'sjis_kddi' => 'SJIS-KDDI',
  'sjis_softbank' => 'SJIS-SoftBank',
  # The emoji of the carriers' UTF-8 (their other codes are the code points themselves).
  'utf8_docomo' => 'UTF8-DoCoMo',
  'utf8_kddi' => 'UTF8-KDDI',
  'utf8_softbank' => 'UTF8-SoftBank',
  # ---- Korean (EUC-KR, CP949)
  'euc_kr' => 'EUC-KR',
  'cp949' => 'CP949',

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
  'gb2312' => 'GB2312',
  'gb12345' => 'GB12345',
  'gbk' => 'GBK',
  'gb18030' => 'GB18030',
  'gb18030_2005' => 'GB18030',

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)
  'big5' => 'Big5',
  'cp950' => 'CP950',
  'big5_hkscs' => 'Big5-HKSCS',
  'cp951' => 'CP951',
  'big5_uao' => 'Big5-UAO',

  # ---- Special (MacJapanese, Emacs-Mule)
  'stateless_iso_2022_jp' => 'stateless-ISO-2022-JP',
  'stateless_iso_2022_jp_kddi' => 'stateless-ISO-2022-JP-KDDI',

  # ---- Single-byte (the remaining single-byte encodings)

  'iso_8859_2' => 'ISO-8859-2',
  'iso_8859_3' => 'ISO-8859-3',
  'iso_8859_4' => 'ISO-8859-4',
  'iso_8859_5' => 'ISO-8859-5',
  'iso_8859_6' => 'ISO-8859-6',
  'iso_8859_7' => 'ISO-8859-7',
  'iso_8859_8' => 'ISO-8859-8',
  'iso_8859_9' => 'ISO-8859-9',
  'iso_8859_10' => 'ISO-8859-10',
  'iso_8859_11' => 'ISO-8859-11',
  'iso_8859_13' => 'ISO-8859-13',
  'iso_8859_14' => 'ISO-8859-14',
  'iso_8859_15' => 'ISO-8859-15',
  'iso_8859_16' => 'ISO-8859-16',
  'windows_1250' => 'Windows-1250',
  'windows_1251' => 'Windows-1251',
  'windows_1252' => 'Windows-1252',
  'windows_1253' => 'Windows-1253',
  'windows_1254' => 'Windows-1254',
  'windows_1255' => 'Windows-1255',
  'windows_1256' => 'Windows-1256',
  'windows_1257' => 'Windows-1257',
  'windows_874' => 'Windows-874',
  'koi8_r' => 'KOI8-R',
  'koi8_u' => 'KOI8-U',
  'tis_620' => 'TIS-620',
  'ibm437' => 'IBM437',
  'ibm720' => 'IBM720',
  'ibm737' => 'IBM737',
  'ibm775' => 'IBM775',
  'cp850' => 'CP850',
  'ibm852' => 'IBM852',
  'cp852' => 'CP852',
  'ibm855' => 'IBM855',
  'cp855' => 'CP855',
  'ibm857' => 'IBM857',
  'ibm860' => 'IBM860',
  'ibm861' => 'IBM861',
  'ibm862' => 'IBM862',
  'ibm863' => 'IBM863',
  'ibm864' => 'IBM864',
  'ibm865' => 'IBM865',
  'ibm866' => 'IBM866',
  'ibm869' => 'IBM869',
  'mac_croatian' => 'macCroatian',
  'mac_cyrillic' => 'macCyrillic',
  'mac_greek' => 'macGreek',
  'mac_iceland' => 'macIceland',
  'mac_roman' => 'macRoman',
  'mac_romania' => 'macRomania',
  'mac_turkish' => 'macTurkish',
  'mac_ukraine' => 'macUkraine',
}.freeze

def bytes_of(code, encoding)
  if encoding.start_with?('UTF8-') then [code].pack('U').b # the carriers' UTF-8
  elsif code < 0x100 then [code].pack('C')
  elsif code < 0x10000 then [code].pack('n')
  elsif code < 0x1000000 then [code >> 16, code & 0xFFFF].pack('Cn')
  else [code].pack('N') # the four-byte codes of GB18030
  end
end

def convert(bytes, encoding)
  bytes.dup.force_encoding(encoding).encode('UTF-8').b.unpack('U*')
rescue Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
  nil
end

# The reasons of the differences to fix on Ruby's side (each a short
# description, printed by the check).
CARRIER_EMOJI_FINAL = "Ruby's emoji table predates the final mapping of EmojiSources.txt"
EUC_KR_POSTAL_CODE_MARK = "Ruby's converter lacks the postal code mark of KS X 1001:2002"
GB18030_2022_PUA = "GB 18030-2022 maps it out of the private use area (Ruby's converter: GB 18030-2000)"
GB18030_2005_SWAP = "GB 18030-2005 swapped U+1E3F and U+E7C7 (Ruby's converter: GB 18030-2000)"
HKSCS_2016 = "HKSCS-2016 changed the mapping (Ruby's converter: HKSCS-2008)"
BIG5_UAO_250 = "Big5-UAO 2.50 changed the mapping (Ruby's converter: 2.41)"
KDDI_EMOJI_ROW = "an emoji row of KDDI (Ruby's table puts an NEC-selected IBM extension there)"
MAC_CURRENT_APPLE_TABLE = "Apple's current table (Ruby's converter: an older version of it)"

# The differences between Naraku and Ruby's converters where the converter is
# wrong (Naraku follows the correct data, and Ruby's converter is to be
# fixed): encoding => {code => [Naraku's mapping, Ruby's mapping, the
# reason]}. They do not fail the check.
RUBY_SIDE_FIXES = {
  'SJIS-DoCoMo' => { 0xF9A7 => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL] },
  'SJIS-KDDI' => { 0xF65A => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL],
                   0xF3D1 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], CARRIER_EMOJI_FINAL] },
  # 0xF061 and 0xF6E9 are the same emoji (sjis-softbank-user-defined-area-as-softbank-emoji).
  'SJIS-SoftBank' => { 0xF961 => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL],
                       0xF061 => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL],
                       0xFBB0 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], CARRIER_EMOJI_FINAL],
                       0xF6E9 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], CARRIER_EMOJI_FINAL] },
  # The same emoji in the carriers' UTF-8.
  'UTF8-DoCoMo' => { 0xE702 => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL] },
  'UTF8-KDDI' => { 0xE482 => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL],
                   0xEB10 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], CARRIER_EMOJI_FINAL] },
  'UTF8-SoftBank' => { 0xE021 => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL],
                       0xE510 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], CARRIER_EMOJI_FINAL] },
  # ---- Korean (EUC-KR, CP949)
  # The postal code mark of KS X 1001:2002 (2-72): Ruby does not convert it.
  'EUC-KR' => { 0xA2E8 => [[0x327E], nil, EUC_KR_POSTAL_CODE_MARK] },

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
  # Ruby's converter is GB 18030-2000. The 18 two-byte codes that GB
  # 18030-2022 moved out of the private use area (L2/23-003), and the change of
  # GB 18030-2005 (U+1E3F to 0xA8BC, U+E7C7 to 0x8135F437).
  'GB18030' => {
    0xA6D9 => [[0xFE10], [0xE78D], GB18030_2022_PUA],
    0xA6DA => [[0xFE12], [0xE78E], GB18030_2022_PUA],
    0xA6DB => [[0xFE11], [0xE78F], GB18030_2022_PUA],
    0xA6DC => [[0xFE13], [0xE790], GB18030_2022_PUA],
    0xA6DD => [[0xFE14], [0xE791], GB18030_2022_PUA],
    0xA6DE => [[0xFE15], [0xE792], GB18030_2022_PUA],
    0xA6DF => [[0xFE16], [0xE793], GB18030_2022_PUA],
    0xA6EC => [[0xFE17], [0xE794], GB18030_2022_PUA],
    0xA6ED => [[0xFE18], [0xE795], GB18030_2022_PUA],
    0xA6F3 => [[0xFE19], [0xE796], GB18030_2022_PUA],
    0xFE59 => [[0x9FB4], [0xE81E], GB18030_2022_PUA],
    0xFE61 => [[0x9FB5], [0xE826], GB18030_2022_PUA],
    0xFE66 => [[0x9FB6], [0xE82B], GB18030_2022_PUA],
    0xFE67 => [[0x9FB7], [0xE82C], GB18030_2022_PUA],
    0xFE6D => [[0x9FB8], [0xE832], GB18030_2022_PUA],
    0xFE7E => [[0x9FB9], [0xE843], GB18030_2022_PUA],
    0xFE90 => [[0x9FBA], [0xE854], GB18030_2022_PUA],
    0xFEA0 => [[0x9FBB], [0xE864], GB18030_2022_PUA],
    0xA8BC => [[0x1E3F], [0xE7C7], GB18030_2005_SWAP],
    0x8135F437 => [[0xE7C7], [0x1E3F], GB18030_2005_SWAP],
  },

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)
  # HKSCS-2016 (Ruby's converter: HKSCS-2008) and Big5-UAO 2.50 (Ruby's converter: 2.41).
  'Big5-HKSCS' => { 0x8FA8 => [[0x270F0], [0x2F9B2], HKSCS_2016],
                    0x91B5 => [[0x2A3ED], [0x3D1D], HKSCS_2016],
                    0x9D73 => [[0x9FD0], [0x4CA4], HKSCS_2016] },
  'Big5-UAO' => (0..9).to_h { [0x9841 + it, [[0x2776 + it], [0x278A + it], BIG5_UAO_250]] },

  # ---- Special (MacJapanese, Emacs-Mule)
  # The emoji of KDDI in the JIS form (as SJIS-KDDI F65A and F3D1), and the
  # emoji rows 85..91 of KDDI: Ruby's table puts the NEC-selected IBM
  # extensions into the cells of the emoji row 91 without an emoji
  # (0x7B74..0x7B7E), where KDDI's table has no character.
  'stateless-ISO-2022-JP-KDDI' => {
    0x92F5BB => [[0x2757], [0x2762], CARRIER_EMOJI_FINAL],
    0x92FAD3 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], CARRIER_EMOJI_FINAL],
    **{ 0x92FBF4 => 0x8D76, 0x92FBF5 => 0xFA23, 0x92FBF6 => 0x8ECF, 0x92FBF7 => 0xFA24, 0x92FBF8 => 0xFA25,
        0x92FBF9 => 0x9067, 0x92FBFA => 0x90DE, 0x92FBFB => 0xFA26, 0x92FBFC => 0x9115, 0x92FBFD => 0x9127,
        0x92FBFE => 0x91DA }.transform_values { [nil, [it], KDDI_EMOJI_ROW] },
  },

  # ---- Single-byte (the remaining single-byte encodings)

  # Ruby's mac converters follow Apple's tables before the changes recorded in their headers.
  'macCroatian' => {
    0xBD => [[0x03A9], [0x2126], MAC_CURRENT_APPLE_TABLE],
    0xDB => [[0x20AC], [0x00A4], MAC_CURRENT_APPLE_TABLE],
  },
  'macCyrillic' => {
    0xA2 => [[0x0490], [0x00A2], MAC_CURRENT_APPLE_TABLE],
    0xB6 => [[0x0491], [0x2202], MAC_CURRENT_APPLE_TABLE],
    0xFF => [[0x20AC], [0x00A4], MAC_CURRENT_APPLE_TABLE],
  },
  'macGreek' => {
    0x9C => [[0x20AC], [0x00AD], MAC_CURRENT_APPLE_TABLE],
    0xAF => [[0x00B7], [0x0387], MAC_CURRENT_APPLE_TABLE],
    0xFF => [[0x00AD], nil, MAC_CURRENT_APPLE_TABLE],
  },
  'macIceland' => {
    0xBD => [[0x03A9], [0x2126], MAC_CURRENT_APPLE_TABLE],
    0xDB => [[0x20AC], [0x00A4], MAC_CURRENT_APPLE_TABLE],
  },
  'macRoman' => {
    0xBD => [[0x03A9], [0x2126], MAC_CURRENT_APPLE_TABLE],
    0xDB => [[0x20AC], [0x00A4], MAC_CURRENT_APPLE_TABLE],
  },
  'macRomania' => {
    0xAF => [[0x0218], [0x015E], MAC_CURRENT_APPLE_TABLE],
    0xBD => [[0x03A9], [0x2126], MAC_CURRENT_APPLE_TABLE],
    0xBF => [[0x0219], [0x015F], MAC_CURRENT_APPLE_TABLE],
    0xDB => [[0x20AC], [0x00A4], MAC_CURRENT_APPLE_TABLE],
    0xDE => [[0x021A], [0x0162], MAC_CURRENT_APPLE_TABLE],
    0xDF => [[0x021B], [0x0163], MAC_CURRENT_APPLE_TABLE],
  },
  'macTurkish' => {
    0xBD => [[0x03A9], [0x2126], MAC_CURRENT_APPLE_TABLE],
  },
  'macUkraine' => {
    0xFF => [[0x20AC], [0x00A4], MAC_CURRENT_APPLE_TABLE],
  },
}.freeze

failures = []
ENCODINGS.each do |name, encoding|
  charset = CompatRules.charset(name)
  skipped = Hash.new(0)
  fixed_on_ruby_side = Hash.new { |h, k| h[k] = [] }
  differences = charset.codes.filter_map do |code|
    expected = charset.unicode[code] ? [charset.unicode[code]] : charset.sequences[code]
    actual = convert(bytes_of(code, encoding), encoding)
    next if expected == actual

    fix = RUBY_SIDE_FIXES.dig(encoding, code)
    if fix && fix[0] == expected && fix[1] == actual
      fixed_on_ruby_side[fix[2]] << format('%X', code)
      next
    end

    # A code mapped to a sequence of JIS X 0213 is missing in Ruby's converter
    # (Ruby's enc/trans/JIS/JISX0213-1%UCS@BMP.src comments them out), and so are the
    # codes of `unconverted` (by their reasons).
    if actual.nil?
      reason = charset.unconverted[code] || (charset.sequences.key?(code) && CompatRules::NOT_IN_RUBY_CONVERTER)
      if reason
        skipped[reason] += 1
        next
      end
    end

    format('  %<code>X: Naraku %<naraku>s / Ruby %<ruby>s',
           code:, naraku: expected ? expected.map { format('U+%04X', it) }.join(' ') : 'none',
           ruby: actual ? actual.map { format('U+%04X', it) }.join(' ') : 'none')
  end
  unconverted = skipped.map { |reason, count| "#{count} #{reason}" }
  fixed = fixed_on_ruby_side.map { |reason, codes| "#{codes.join(', ')}: #{reason}" }
  puts "#{encoding}: #{charset.codes.size} codes, #{differences.size} differences" \
       "#{" (not converted by Ruby: #{unconverted.join(', ')})" unless unconverted.empty?}" \
       "#{" (to be fixed on Ruby's side: #{fixed.join('; ')})" unless fixed.empty?}"
  failures << [encoding, differences] unless differences.empty?
end

unless failures.empty?
  failures.each do |encoding, differences|
    warn "#{encoding}:"
    differences.each { warn it }
  end
  abort 'The mappings differ from Ruby\'s converters. Update CONVERTER_ALIGNMENTS in tools/lib/compat_rules.rb ' \
        '(after checking that the converter is not wrong).'
end
