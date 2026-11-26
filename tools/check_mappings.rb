# frozen_string_literal: true

# Checks the mappings "code -> Unicode" of the compat charsets (the original
# tables with the alignments, `tools/compat_rules.rb`) against Ruby's
# converters (`String#encode` to UTF-8).
#
# The converters stay in Ruby outside Naraku, so this is the only comparison
# with Ruby (an exception of tests-against-expected-results). It is a check task, not a unit test, and it
# compares only the mappings, not the properties, the case folding or the case
# mapping. It does not use the features Naraku replaces: the input bytes are
# built from integers, and the output bytes are read with `unpack('U*')`.
#
# Usage (with Ruby VERSION):
#
#   ruby tools/check_mappings.rb VERSION

require_relative 'compat_rules'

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
  # ---- Korean (EUC-KR, CP949)

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
  'gb2312' => 'GB2312',
  'gb12345' => 'GB12345',
  'gbk' => 'GBK',
  'gb18030' => 'GB18030',
  'gb18030_2005' => 'GB18030',

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)

  # ---- Special (MacJapanese, Emacs-Mule)

  # ---- Single-byte (the remaining single-byte encodings)

}.freeze

def bytes_of(code)
  if code < 0x100 then [code].pack('C')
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

# The differences that are fixed on Ruby's side (errors of Ruby's converters
# that the integration fixes; Naraku follows the correct data from the start,
# match-ruby-converters-by-explicit-diffs): encoding => {code => [Naraku's
# mapping, Ruby's mapping, the proposal]}. They do not fail the check.
RUBY_SIDE_FIXES = {
  'SJIS-DoCoMo' => { 0xF9A7 => [[0x2757], [0x2762], 'carrier-emoji-tables-to-final-mapping'] },
  'SJIS-KDDI' => { 0xF65A => [[0x2757], [0x2762], 'carrier-emoji-tables-to-final-mapping'],
                   0xF3D1 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], 'carrier-emoji-tables-to-final-mapping'] },
  # 0xF061 and 0xF6E9 are the same emoji (sjis-softbank-user-defined-area-as-softbank-emoji).
  'SJIS-SoftBank' => { 0xF961 => [[0x2757], [0x2762], 'carrier-emoji-tables-to-final-mapping'],
                       0xF061 => [[0x2757], [0x2762], 'carrier-emoji-tables-to-final-mapping'],
                       0xFBB0 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], 'carrier-emoji-tables-to-final-mapping'],
                       0xF6E9 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], 'carrier-emoji-tables-to-final-mapping'] },
  # ---- Korean (EUC-KR, CP949)

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
  # gb18030-2022: Ruby's converter is GB 18030-2000. The 18 two-byte codes
  # that GB 18030-2022 moved out of the private use area (L2/23-003), and the
  # change of GB 18030-2005 (U+1E3F to 0xA8BC, U+E7C7 to 0x8135F437).
  'GB18030' => {
    0xA6D9 => [[0xFE10], [0xE78D], 'gb18030-2022'],
    0xA6DA => [[0xFE12], [0xE78E], 'gb18030-2022'],
    0xA6DB => [[0xFE11], [0xE78F], 'gb18030-2022'],
    0xA6DC => [[0xFE13], [0xE790], 'gb18030-2022'],
    0xA6DD => [[0xFE14], [0xE791], 'gb18030-2022'],
    0xA6DE => [[0xFE15], [0xE792], 'gb18030-2022'],
    0xA6DF => [[0xFE16], [0xE793], 'gb18030-2022'],
    0xA6EC => [[0xFE17], [0xE794], 'gb18030-2022'],
    0xA6ED => [[0xFE18], [0xE795], 'gb18030-2022'],
    0xA6F3 => [[0xFE19], [0xE796], 'gb18030-2022'],
    0xFE59 => [[0x9FB4], [0xE81E], 'gb18030-2022'],
    0xFE61 => [[0x9FB5], [0xE826], 'gb18030-2022'],
    0xFE66 => [[0x9FB6], [0xE82B], 'gb18030-2022'],
    0xFE67 => [[0x9FB7], [0xE82C], 'gb18030-2022'],
    0xFE6D => [[0x9FB8], [0xE832], 'gb18030-2022'],
    0xFE7E => [[0x9FB9], [0xE843], 'gb18030-2022'],
    0xFE90 => [[0x9FBA], [0xE854], 'gb18030-2022'],
    0xFEA0 => [[0x9FBB], [0xE864], 'gb18030-2022'],
    0xA8BC => [[0x1E3F], [0xE7C7], 'gb18030-2022'],
    0x8135F437 => [[0xE7C7], [0x1E3F], 'gb18030-2022'],
  },

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)

  # ---- Special (MacJapanese, Emacs-Mule)

  # ---- Single-byte (the remaining single-byte encodings)

}.freeze

failures = []
ENCODINGS.each do |name, encoding|
  charset = CompatRules.charset(name)
  skipped = Hash.new(0)
  fixed_on_ruby_side = []
  differences = charset.codes.filter_map do |code|
    expected = charset.unicode[code] ? [charset.unicode[code]] : charset.sequences[code]
    actual = convert(bytes_of(code), encoding)
    next if expected == actual

    fix = RUBY_SIDE_FIXES.dig(encoding, code)
    if fix && fix[0] == expected && fix[1] == actual
      fixed_on_ruby_side << format('%<code>X (%<proposal>s)', code:, proposal: fix[2])
      next
    end

    # A code mapped to a sequence of JIS X 0213 is missing in Ruby's converter
    # (unmappable-codes-by-reason: missing-in-ruby-converter), and so are the
    # codes of `unconverted` (by their reasons).
    if actual.nil?
      reason = charset.unconverted[code] || (charset.sequences.key?(code) && 'missing-in-ruby-converter')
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
  puts "#{encoding}: #{charset.codes.size} codes, #{differences.size} differences" \
       "#{" (not converted by Ruby: #{unconverted.join(', ')})" unless unconverted.empty?}" \
       "#{" (to be fixed on Ruby's side: #{fixed_on_ruby_side.join(', ')})" unless fixed_on_ruby_side.empty?}"
  failures << [encoding, differences] unless differences.empty?
end

unless failures.empty?
  failures.each do |encoding, differences|
    warn "#{encoding}:"
    differences.each { warn it }
  end
  abort 'The mappings differ from Ruby\'s converters. Update CONVERTER_ALIGNMENTS in tools/compat_rules.rb ' \
        '(after checking that the converter is not wrong).'
end
