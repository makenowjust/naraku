# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the consistent charsets of the replicas of EUC-JP (eucJP-ms,
# CP51932 and EUC-JIS-2004) and of Shift_JIS-2004, with expected values.
class JisX0213Test < Minitest::Test
  CP51932 = Naraku::Encoding::CP51932
  EUCJP_MS = Naraku::Encoding::EUCJP_MS
  EUC_JIS_2004 = Naraku::Encoding::EUC_JIS_2004
  SHIFT_JIS_2004 = Naraku::Encoding::SHIFT_JIS_2004

  def consistent(enc, op, str)
    read, out, error, = enc.case_map(op, str.b, mode: :consistent)
    assert_equal [str.bytesize, 0], [read, error]
    out
  end

  def test_replicas_keep_the_compat_charset_of_euc_jp
    # The compat charset is the one of EUC-JP (as Onigmo's replicas).
    assert_equal [0xA9B7], EUC_JIS_2004.fold(0xA9B7) # À (JIS X 0213 1-9-23): no fold in EUC-JP
    assert_equal [0xA3E1], CP51932.fold(0xA3C1) # Ａ
  end

  def test_euc_jis2004
    # The letters of JIS X 0213 have case in the consistent charset.
    assert_equal [0xA9D6], EUC_JIS_2004.fold(0xA9B7, mode: :consistent) # À → à
    assert_equal "\xA9\xB7".b, consistent(EUC_JIS_2004, :upcase, "\xA9\xD6")
    # Plane 2 (after SS3).
    assert EUC_JIS_2004.has?(0x8FA1A1, 'Han', mode: :consistent) # 𠂉
    # A code mapped to a sequence (か゚) has the properties of its base
    # character, and no case.
    assert EUC_JIS_2004.has?(0xA4F7, 'Hiragana', mode: :consistent)
    assert_equal [0xA4F7], EUC_JIS_2004.fold(0xA4F7, mode: :consistent)
    assert_equal "\xA4\xF7".b, consistent(EUC_JIS_2004, :upcase, "\xA4\xF7")
    # JIS X 0213 1-17 and 1-79 are FULLWIDTH MACRON and FULLWIDTH YEN SIGN (as Ruby).
    assert EUC_JIS_2004.has?(0xA1B1, 'Sk', mode: :consistent)
    assert EUC_JIS_2004.has?(0xA1EF, 'Sc', mode: :consistent)
  end

  def test_shift_jis2004
    # Shift_JIS-2004 is not in Ruby: its compat charset is the consistent one.
    assert_equal [0x8575], SHIFT_JIS_2004.fold(0x8556) # À → à
    assert_equal [0x8575], SHIFT_JIS_2004.fold(0x8556, mode: :consistent)
    assert_equal [[1, 0x8556]], SHIFT_JIS_2004.unfold([0x8575])
    assert SHIFT_JIS_2004.has?(0xF040, 'Han') # 𠂉 (plane 2), not a user-defined area
    refute SHIFT_JIS_2004.has?(0xF040, 'Co')
    assert SHIFT_JIS_2004.has?(0x82F5, 'Hiragana') # か゚
    assert_equal [0x82F5], SHIFT_JIS_2004.fold(0x82F5)
  end

  def test_cp51932
    # The NEC special characters (row 13) and the NEC-selected IBM extensions
    # (rows 89..92) of Windows-31J, in the EUC form; no JIS X 0212.
    assert CP51932.has?(0xADB5, 'Nl', mode: :consistent) # Ⅰ
    assert_equal [0xFCF1], CP51932.fold(0xADB5, mode: :consistent) # Ⅰ → ⅰ (row 92)
    assert CP51932.has?(0xF9A1, 'Han', mode: :consistent) # 纊
    assert CP51932.has?(0x8FB0A1, 'Cn', mode: :consistent)
  end

  def test_eucjp_ms
    assert_equal [0xA3E1], EUCJP_MS.fold(0xA3C1) # Ａ (the compat charset of EUC-JP)
    # The NEC special characters (row 13) and the IBM extensions (plane 2,
    # rows 83..84): the Roman numerals are one class (the codes of a cased character fold together).
    assert_equal [0x8FF3F3], EUCJP_MS.fold(0xADB5, mode: :consistent) # Ⅰ → ⅰ (IBM)
    assert_equal [0x8FF3F3], EUCJP_MS.fold(0x8FF3FD, mode: :consistent) # Ⅰ (IBM) → ⅰ
    # The user-defined areas map to the private use area.
    assert EUCJP_MS.has?(0xF5A1, 'Co', mode: :consistent)
    assert EUCJP_MS.has?(0x8FFEFE, 'Co', mode: :consistent)
    # JIS X 0212 in the Windows style: 0x8FA2B7 is FULLWIDTH TILDE.
    assert EUCJP_MS.has?(0x8FA2B7, 'Sm', mode: :consistent)
  end
end
