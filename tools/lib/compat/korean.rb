# frozen_string_literal: true

# Korean: EUC-KR (and its alias eucKR), CP949.
# The charsets, quirks and alignments of this family (see
# tools/lib/compat_rules.rb for define_charset, quirk, quirk_charsets and
# alignment).
#
# Both compat charsets get cjk-multibyte-word-graph-print-only and
# punct-property-is-posix-punct through CJK_CHARSETS
# (tools/lib/compat/cjk_common.rb).
module CompatRules
  # The bytes of a double-byte character of EUC-KR (both bytes).
  EUC_KR_BYTES = (0xA1..0xFE).to_a.freeze
  # The double-byte codes of the EUC-KR structure.
  EUC_KR_DOUBLE_CODES = EUC_KR_BYTES.product(EUC_KR_BYTES).map { |l, t| (l << 8) | t }.freeze
  # The double-byte codes of the CP949 structure (Unified Hangul Code): first
  # bytes 0x81..0xFE, second bytes 0x41..0x5A, 0x61..0x7A and 0x81..0xFE.
  CP949_DOUBLE_CODES =
    [*0x81..0xFE].product([*0x41..0x5A, *0x61..0x7A, *0x81..0xFE]).map { |l, t| (l << 8) | t }.freeze

  define_charset('euc_kr') do |name|
    # KS X 1001 (KSX1001.TXT; its first column is the KS X 1001 code, the EUC
    # code is it with 0x8080), and ASCII for 0x00..0x7F.
    unicode = {}
    (0x00..0x7F).each { unicode[it] = it }
    read_mapping('KSX1001.TXT', 2).each { |ksc, u| unicode[ksc | 0x8080] = u }
    align(name, unicode)
    # euc-kr-0xa2e8-postal-code-mark (a character of the standard that Ruby's
    # converter lacks): KS X 1001:2002 added the postal code mark at 2-72
    # (0xA2E8), and EUC-KR is KS X 1001 itself, so it follows the current
    # edition. U+327E CIRCLED HANGUL IEUNG U was added in Unicode 4.1 for it
    # (NamesList.txt: "* postal code mark"; DerivedAge.txt: 4.1). KSX1001.TXT
    # (older) and Ruby's converter do not have it (a difference to fix on
    # Ruby's side, RUBY_SIDE_FIXES of tools/check_mappings.rb). Not in CP949:
    # Microsoft's table has no 0xA2E8.
    raise 'KSX1001.TXT maps 0xA2E8' if unicode.key?(0xA2E8)

    unicode[0xA2E8] = 0x327E
    # Every double-byte code of the EUC-KR structure is a valid character, mapped or not.
    codes = (unicode.keys + EUC_KR_DOUBLE_CODES).uniq.sort
    Charset.new(name:, encoding: 'EUC-KR', codes:, unicode:, place: {})
  end

  define_charset('cp949') do |name|
    # Microsoft's CP949 (CP949.TXT). Its lines without a mapping (0x80 and the
    # lead bytes) are not entries: the single byte 0x80 is a valid character of
    # the scheme (as Onigmo's) without a Unicode mapping.
    unicode = read_mapping('CP949.TXT', 2).to_h
    align(name, unicode)
    # Every code of the CP949 structure (0x80 and the double-byte codes) is a valid character, mapped or not.
    codes = (unicode.keys + [0x80] + CP949_DOUBLE_CODES).uniq.sort
    Charset.new(name:, encoding: 'CP949', codes:, unicode:, place: {})
  end

  alignment(
    id: 'euc-kr-0xa2e6-euro-sign', charset: 'euc_kr', code: 0xA2E6, from: nil, to: 0x20AC,
    reason: 'KS X 1001:1998 added EURO SIGN at 2-70 (0xA2E6); KSX1001.TXT (made from the UHC table of Unicode 2.0) ' \
            'does not have it. Ruby maps it as CP949 (CP949.TXT) does.',
    source: 'Ruby enc/trans/euckr-tbl.rb: ["A2E6",0x20AC] (f587347c28, Bug #10149 "add missing euro and registered signs").'
  )

  alignment(
    id: 'euc-kr-0xa2e7-registered-sign', charset: 'euc_kr', code: 0xA2E7, from: nil, to: 0x00AE,
    reason: 'KS X 1001:1998 added REGISTERED SIGN at 2-71 (0xA2E7); KSX1001.TXT does not have it. Ruby maps it ' \
            'as CP949 (CP949.TXT) does.',
    source: 'Ruby enc/trans/euckr-tbl.rb: ["A2E7",0x00AE] (f587347c28, Bug #10149 "add missing euro and registered signs").'
  )
end
