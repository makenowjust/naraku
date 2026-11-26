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

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)

  # ---- Special (MacJapanese, Emacs-Mule)
  'stateless_iso_2022_jp' => 'stateless-ISO-2022-JP',
  'stateless_iso_2022_jp_kddi' => 'stateless-ISO-2022-JP-KDDI',

  # ---- Single-byte (the remaining single-byte encodings)

}.freeze

def bytes_of(code)
  if code < 0x100 then [code].pack('C')
  elsif code < 0x10000 then [code].pack('n')
  else [code >> 16, code & 0xFFFF].pack('Cn')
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

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)

  # ---- Special (MacJapanese, Emacs-Mule)
  # The emoji of KDDI in the JIS form (as SJIS-KDDI F65A and F3D1), and
  # stateless-iso-2022-jp-kddi-emoji-rows: Ruby's table puts the NEC-selected IBM extensions
  # into the cells of the emoji row 91 without an emoji (0x7B74..0x7B7E).
  'stateless-ISO-2022-JP-KDDI' => {
    0x92F5BB => [[0x2757], [0x2762], 'carrier-emoji-tables-to-final-mapping'],
    0x92FAD3 => [[0x1F1EC, 0x1F1E7], [0x1F1FA, 0x1F1F0], 'carrier-emoji-tables-to-final-mapping'],
    **{ 0x92FBF4 => 0x8D76, 0x92FBF5 => 0xFA23, 0x92FBF6 => 0x8ECF, 0x92FBF7 => 0xFA24, 0x92FBF8 => 0xFA25,
        0x92FBF9 => 0x9067, 0x92FBFA => 0x90DE, 0x92FBFB => 0xFA26, 0x92FBFC => 0x9115, 0x92FBFD => 0x9127,
        0x92FBFE => 0x91DA }.transform_values { [nil, [it], 'stateless-iso-2022-jp-kddi-emoji-rows'] },
  },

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
