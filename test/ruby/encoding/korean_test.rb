# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../tools/lib/compat_rules'

# Tests of the data of the Korean encodings (EUC-KR, CP949) made by their
# specification (`tools/lib/compat/korean.rb`). The expected values of the
# charsets are in test/cases/korean.txt (`rake test:c`).
class KoreanTest < Minitest::Test
  def test_charset_data
    euc_kr = CompatRules.charset('euc_kr')
    # KS X 1001 in the EUC form: 0x3021 of KSX1001.TXT is 0xB0A1.
    assert_equal 0xAC00, euc_kr.unicode[0xB0A1] # 가
    assert_equal 0x4F3D, euc_kr.unicode[0xCAA1] # 伽
    # euc-kr-0xa2e6-euro-sign and euc-kr-0xa2e7-registered-sign (KS X 1001:1998).
    assert_equal 0x20AC, euc_kr.unicode[0xA2E6]
    assert_equal 0x00AE, euc_kr.unicode[0xA2E7]
    # euc-kr-0xa2e8-postal-code-mark: the postal code mark of KS X 1001:2002 (Ruby's converter lacks it).
    assert_equal 0x327E, euc_kr.unicode[0xA2E8]
    # Every double-byte code of the structure is valid, mapped or not.
    assert_equal 128 + (94 * 94), euc_kr.codes.size

    cp949 = CompatRules.charset('cp949')
    assert_equal 0xAC02, cp949.unicode[0x8141] # 갂 (the extension of UHC)
    assert_equal 0xD7A3, cp949.unicode[0xC652] # 힣
    assert_equal 0x20AC, cp949.unicode[0xA2E6]
    # Microsoft's table has no postal code mark.
    assert_nil cp949.unicode[0xA2E8]
    # 0x80 is a valid single byte without a mapping.
    assert_includes cp949.codes, 0x80
    assert_nil cp949.unicode[0x80]
    assert_equal 128 + 1 + (126 * 178), cp949.codes.size
    # EUC-KR is a part of CP949, with the same mappings (but the postal code mark).
    euc_kr.unicode.each do |code, u|
      assert_equal u, cp949.unicode[code], format('%X', code) unless code == 0xA2E8
    end
  end
end
