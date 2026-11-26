# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../tools/compat_rules'

# Tests of the Korean encodings (EUC-KR, CP949): the compat and consistent
# charsets, with expected values. The schemes are tested in cjk_scheme_test.rb.
class KoreanTest < Minitest::Test
  EUC_KR = Naraku::Encoding::EUC_KR
  CP949 = Naraku::Encoding::CP949
  KOREAN = [EUC_KR, CP949].freeze

  def test_charset_data
    euc_kr = CompatRules.charset('euc_kr')
    # KS X 1001 in the EUC form: 0x3021 of KSX1001.TXT is 0xB0A1.
    assert_equal 0xAC00, euc_kr.unicode[0xB0A1] # 가
    assert_equal 0x4F3D, euc_kr.unicode[0xCAA1] # 伽
    # euc-kr-0xa2e6-euro-sign and euc-kr-0xa2e7-registered-sign (KS X 1001:1998).
    assert_equal 0x20AC, euc_kr.unicode[0xA2E6]
    assert_equal 0x00AE, euc_kr.unicode[0xA2E7]
    # euc-kr-0xa2e8-postal-code-mark: the postal code mark of KS X 1001:2002 (missing-in-ruby-converter).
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

  def test_compat_charset
    KOREAN.each do |enc|
      # cjk-multibyte-word-graph-print-only: a multibyte character is word,
      # graph and print, and has no other property.
      [0xB0A1, 0xA1A1, 0xA3C1, 0xA3B0, 0xC9A1, 0xA2E8].each do |code|
        %w[Word Graph Print].each { |prop| assert enc.has?(code, prop), "#{enc.name} #{code.to_s(16)} #{prop}" }
        %w[Alpha Upper Digit Space Punct Cntrl].each do |prop|
          refute enc.has?(code, prop), "#{enc.name} #{code.to_s(16)} #{prop}"
        end
      end
      # The names of Unicode properties are not available.
      refute enc.prop_named?(Naraku::Encoding.prop_lookup('Hangul'))
      # The case folding and the case mapping only among ASCII.
      assert_equal [0x61], enc.fold(0x41)
      assert_equal [0xA3C1], enc.fold(0xA3C1) # Ａ
      assert_equal [0xA5C1], enc.fold(0xA5C1) # Α
      assert_equal "A\xA3\xE1".b, enc.case_map(:upcase, "a\xA3\xE1".b)[1]
    end
    # The single byte 0x80 of CP949 has no property.
    refute CP949.has?(0x80, 'Word')
    refute CP949.has?(0x80, 'Print')
  end

  def test_consistent_properties
    KOREAN.each do |enc|
      assert enc.has?(0xB0A1, 'Hangul', mode: :consistent), enc.name # 가
      assert enc.has?(0xB0A1, 'Alpha', mode: :consistent)
      assert enc.has?(0xCAA1, 'Han', mode: :consistent) # 伽
      assert enc.has?(0xA1A1, 'Space', mode: :consistent) # the ideographic space
      refute enc.has?(0xA1A2, 'Word', mode: :consistent) # 、
      assert enc.has?(0xA3C1, 'Lu', mode: :consistent) # Ａ
      assert enc.has?(0xA2E6, 'Sc', mode: :consistent) # €
      assert enc.has?(0xA5B0, 'Nl', mode: :consistent) # Ⅰ
      # The rows 41 and 94 of KS X 1001 are the user-defined areas (Co); the
      # other unmapped codes are unassigned (Cn).
      assert enc.has?(0xC9A1, 'Co', mode: :consistent)
      assert enc.has?(0xFEFE, 'Co', mode: :consistent)
      refute enc.has?(0xA2E9, 'Assigned', mode: :consistent)
    end
    # euc-kr-0xa2e8-postal-code-mark: U+327E CIRCLED HANGUL IEUNG U (So, Hangul) in EUC-KR; Cn in CP949.
    assert EUC_KR.has?(0xA2E8, 'So', mode: :consistent)
    assert EUC_KR.has?(0xA2E8, 'Hangul', mode: :consistent)
    refute EUC_KR.has?(0xA2E8, 'Alpha', mode: :consistent)
    refute CP949.has?(0xA2E8, 'Assigned', mode: :consistent)
    assert CP949.has?(0xA2E8, 'Cn', mode: :consistent)
    assert CP949.has?(0x8141, 'Hangul', mode: :consistent) # 갂
    refute CP949.has?(0x80, 'Assigned', mode: :consistent)
    refute CP949.has?(0xC941, 'Co', mode: :consistent) # not in the user-defined area of KS X 1001
  end

  def test_consistent_case
    KOREAN.each do |enc|
      assert_equal [0xA3E1], enc.fold(0xA3C1, mode: :consistent), enc.name # Ａ → ａ
      assert_equal [0xA5E1], enc.fold(0xA5C1, mode: :consistent) # Α → α
      assert_equal [0xACD1], enc.fold(0xACA1, mode: :consistent) # А → а
      assert_equal [0xA5A1], enc.fold(0xA5B0, mode: :consistent) # Ⅰ → ⅰ
      assert_equal [[1, 0xA3C1]], enc.unfold([0xA3E1], mode: :consistent)
      assert_equal "\xA3\xC1\xA5\xC1\xB0\xA1".b, enc.case_map(:upcase, "\xA3\xE1\xA5\xE1\xB0\xA1".b, mode: :consistent)[1]
      # KS X 1001 has the dotless ı (0xA9A5) but not İ: the Turkic upcase of i falls back to I
      # (case-map-falls-back-when-unmappable).
      assert_equal "\xA9\xA5".b, enc.case_map(:downcase, 'I'.b, :turkic, mode: :consistent)[1]
      assert_equal 'I'.b, enc.case_map(:upcase, 'i'.b, :turkic, mode: :consistent)[1]
    end
  end
end
