# frozen_string_literal: true

require_relative '../test_helper'

# Tests of EUC-JP (the scheme, and the compat and consistent charsets), with expected values.
class EucJpTest < Minitest::Test
  EUC_JP = Naraku::Encoding::EUC_JP

  def cprop(name) = Naraku::Encoding.prop_lookup(name)

  def test_next_char
    assert_equal [:valid, 1, 0x41, 0], EUC_JP.next_char('A'.b)
    assert_equal [:valid, 2, 0xA4A2, 0], EUC_JP.next_char("\xA4\xA2".b) # あ
    assert_equal [:valid, 2, 0x8EB1, 0], EUC_JP.next_char("\x8E\xB1".b) # ｱ
    assert_equal [:valid, 3, 0x8FB0A1, 0], EUC_JP.next_char("\x8F\xB0\xA1".b) # 丂 (JIS X 0212)
    assert_equal [:incomplete, 1, 0, 1], EUC_JP.next_char("\xA4".b)
    assert_equal [:incomplete, 1, 0, 1], EUC_JP.next_char("\x8F\xB0".b)
    assert_equal :invalid, EUC_JP.next_char("\xA4A".b).first
    assert_equal :invalid, EUC_JP.next_char("\x80".b).first
    assert_equal 2, EUC_JP.invalid_span("\x8F\xB0A".b)
  end

  def test_encode
    assert_equal "\xA4\xA2".b, EUC_JP.encode(0xA4A2)
    assert_equal "\x8F\xB0\xA1".b, EUC_JP.encode(0x8FB0A1)
    assert_equal :invalid_code, EUC_JP.encode_with_status(0x8FA1).first
  end

  def test_char_head
    s = "A\xA4\xA2\x8F\xB0\xA1\x8E\xB1".b
    assert_equal([0, 1, 1, 3, 3, 3, 6, 6], (0...s.bytesize).map { EUC_JP.char_head(s, it) })
    # A run of trail bytes pairs from its start (or from SS3).
    s = "\x8F\xA1\xA1\xA1\xA1".b
    assert_equal([0, 0, 0, 3, 3], (0...s.bytesize).map { EUC_JP.char_head(s, it) })
    # A broken SS3 sequence: the trail byte is covered by the 8F (as UTF-8's
    # broken sequences; Onigmo makes the trail byte its own head).
    s = "\x8F\xA1A".b
    assert_equal([0, 0, 2], (0...s.bytesize).map { EUC_JP.char_head(s, it) })
    # A byte that cannot be a trail byte is not covered.
    s = "\xA4A".b
    assert_equal([0, 1], (0...s.bytesize).map { EUC_JP.char_head(s, it) })
  end

  def test_compat_charset
    # As Shift_JIS: every non-ASCII character is word, graph and print only.
    assert EUC_JP.has?(0xA4A2, 'Word')
    refute EUC_JP.has?(0xA4A2, 'Alpha')
    assert EUC_JP.has?(0x8FB0A1, 'Han')
    # Han of JIS X 0212: rows 16..77 up to 0x8FEDF3, mapped or not.
    assert EUC_JP.has?(0x8FEDF3, 'Han')
    refute EUC_JP.has?(0x8FEDF4, 'Han')
    assert EUC_JP.has?(0x8EB1, 'Katakana')
    # The case folding only among ASCII and JIS X 0208.
    assert_equal [0xA3E1], EUC_JP.fold(0xA3C1) # Ａ
    assert_equal [0x8FAAA1], EUC_JP.fold(0x8FAAA1) # Á of JIS X 0212 does not fold
    assert_equal [0xA2F2], EUC_JP.fold(0xA2F2) # Å
  end

  def test_consistent_charset
    assert EUC_JP.has?(0xA4A2, 'Hiragana', mode: :consistent)
    assert EUC_JP.has?(0xA4A2, 'Alpha', mode: :consistent)
    assert EUC_JP.has?(0x8FAAA1, 'Lu', mode: :consistent)
    # JIS X 0212 Á folds to á, and Å of JIS X 0208 to å of JIS X 0212.
    assert_equal [0x8FABA1], EUC_JP.fold(0x8FAAA1, mode: :consistent)
    assert_equal [0x8FABA9], EUC_JP.fold(0xA2F2, mode: :consistent)
    # The case mapping through Unicode.
    out = EUC_JP.case_map(:upcase, "\x8F\xAB\xA1".b, mode: :consistent)[1]
    assert_equal "\x8F\xAA\xA1".b, out
    # 0x8FA2B7 (TILDE of JIS X 0212) and 0x7E are both U+007E; the reverse table has 0x7E.
    assert EUC_JP.has?(0x8FA2B7, 'Assigned', mode: :consistent)
  end
end
