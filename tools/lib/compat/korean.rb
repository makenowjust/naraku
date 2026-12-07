# frozen_string_literal: true

# Korean: EUC-KR and CP949.
module CompatRules
  # The bytes of a double-byte character of EUC-KR.
  EUC_KR_BYTES = (0xA1..0xFE).to_a.freeze
  EUC_KR_DOUBLE_CODES = EUC_KR_BYTES.product(EUC_KR_BYTES).map { |l, t| (l << 8) | t }.freeze
  # Unified Hangul Code.
  CP949_DOUBLE_CODES =
    [*0x81..0xFE].product([*0x41..0x5A, *0x61..0x7A, *0x81..0xFE]).map { |l, t| (l << 8) | t }.freeze

  define_charset('euc_kr') do |name|
    # The EUC code is the KS X 1001 code with 0x8080.
    unicode = {}
    (0x00..0x7F).each { unicode[it] = it }
    read_mapping('KSX1001.TXT', 2).each { |ksc, u| unicode[ksc | 0x8080] = u }
    align(name, unicode)
    # KS X 1001:2002 added the postal code mark (U+327E) at 0xA2E8. The older
    # KSX1001.TXT and Ruby's converter lack it. CP949 does not have it.
    raise 'KSX1001.TXT maps 0xA2E8' if unicode.key?(0xA2E8)

    unicode[0xA2E8] = 0x327E
    # Every double-byte code of the EUC-KR structure is a valid character, mapped or not.
    codes = (unicode.keys + EUC_KR_DOUBLE_CODES).uniq.sort
    Charset.new(name:, encoding: 'EUC-KR', codes:, unicode:, place: {})
  end

  define_charset('cp949') do |name|
    # The single byte 0x80 is a valid character without a Unicode mapping, as in Onigmo.
    unicode = read_mapping('CP949.TXT', 2).to_h
    align(name, unicode)
    # Every code of the CP949 structure is a valid character, mapped or not.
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
