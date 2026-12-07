# frozen_string_literal: true

require_relative '../test_helper'

# The bytes of a literal that end at the position are read backward only when
# they begin a character.
module EngineBackwardTest
  include NarakuImplementations

  def search(pattern, string, enc)
    new_regexp(pattern.encode(enc.name).b, enc).search(string.encode(enc.name).b, enc, 0)&.to_a
  end

  # In Shift_JIS, `ソ` is 0x83 0x5C: its second byte is `\`.
  def test_literal_in_shift_jis
    enc = Naraku::Encoding::SHIFT_JIS
    assert_nil search('(?<=\\\\)x', 'ソx', enc)
    assert_equal [[3, 4]], search('(?<=\\\\)x', 'ソ\\x', enc)
    assert_equal [[2, 3]], search('(?<=ソ)x', 'ソx', enc)
  end

  # The bytes of `■` (0xA2 0xA3) are in `アＢ` (0xA5 0xA2 0xA3 0xC2).
  def test_literal_in_euc_jp
    enc = Naraku::Encoding::EUC_JP
    assert_nil search('(?<=■)Ｂ', 'アＢ', enc)
    assert_equal [[4, 6]], search('(?<=■)Ｂ', 'ア■Ｂ', enc)
  end

  def test_characters_in_utf16
    enc = Naraku::Encoding::UTF_16LE
    assert_equal [[6, 8]], search('(?<=a.)b', 'a😀b', enc)
    assert_nil search('(?<=..)b', '😀b', enc)
  end
end

NarakuImplementations.test_classes(EngineBackwardTest)
