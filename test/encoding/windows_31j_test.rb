# frozen_string_literal: true

require_relative '../test_helper'

# Tests of Windows-31J (the compat and consistent charsets), with expected values.
class Windows31jTest < Minitest::Test
  WINDOWS_31J = Naraku::Encoding::WINDOWS_31J

  def test_compat_charset
    # The IBM extensions are Han (jis-script-properties-by-jisx0208-rows).
    assert WINDOWS_31J.has?(0xED40, 'Han') # 纊 (NEC-selected IBM extensions)
    assert WINDOWS_31J.has?(0xFA5C, 'Han') # 纊 (IBM extensions)
    refute WINDOWS_31J.has?(0x8754, 'Latin') # Ⅰ (NEC special characters)
    # The Roman numerals do not fold (windows-31j-case-fold-jisx0208-only).
    assert_equal [0x8754], WINDOWS_31J.fold(0x8754)
    assert_equal [0x8281], WINDOWS_31J.fold(0x8260) # Ａ
  end

  def test_consistent_case_fold
    # consistent-charset-case-fold: the codes of a cased character are one
    # class (Ⅰ of NEC and IBM, ⅰ of NEC-selected and IBM); the codes of an
    # uncased one are not (纊).
    [0x8754, 0xFA4A, 0xFA40, 0xEEEF].each do |code|
      assert_equal [0xEEEF], WINDOWS_31J.fold(code, mode: :consistent), format('%X', code)
    end
    assert_equal [[1, 0x8754], [1, 0xFA40], [1, 0xFA4A]], WINDOWS_31J.unfold([0xEEEF], mode: :consistent)
    assert_equal [0xED40], WINDOWS_31J.fold(0xED40, mode: :consistent)
    assert_equal [0xFA5C], WINDOWS_31J.fold(0xFA5C, mode: :consistent)
  end

  def test_consistent_properties
    # The user-defined area maps to the private use area (as Ruby's converter).
    assert WINDOWS_31J.has?(0xF040, 'Co', mode: :consistent)
    assert WINDOWS_31J.has?(0x8754, 'Nl', mode: :consistent)
    assert WINDOWS_31J.has?(0xEEEF, 'Lower', mode: :consistent)
  end
end
