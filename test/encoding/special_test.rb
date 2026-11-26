# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the encodings of the family "Special": MacJapanese (Apple's
# JAPANESE.TXT), Emacs-Mule and its replicas, with expected values.
class SpecialTest < Minitest::Test
  MAC_JAPANESE = Naraku::Encoding::MAC_JAPANESE
  EMACS_MULE = Naraku::Encoding::EMACS_MULE
  STATELESS_ISO_2022_JP = Naraku::Encoding::STATELESS_ISO_2022_JP
  STATELESS_ISO_2022_JP_KDDI = Naraku::Encoding::STATELESS_ISO_2022_JP_KDDI

  def consistent(enc, op, str)
    read, out, error, = enc.case_map(op, str.b, mode: :consistent)
    assert_equal [str.bytesize, 0], [read, error]
    out
  end

  def compat(enc, op, str)
    read, out, error, = enc.case_map(op, str.b)
    assert_equal [str.bytesize, 0], [read, error]
    out
  end

  # ==========================================================================
  # MacJapanese
  # ==========================================================================

  def test_mac_japanese_keeps_the_compat_charset_of_shift_jis
    assert_equal [0x8281], MAC_JAPANESE.fold(0x8260) # Ａ → ａ (as Shift_JIS)
    assert MAC_JAPANESE.has?(0x82A0, 'Hiragana') # あ
    refute MAC_JAPANESE.has?(0x82A0, 'Alpha') # shift-jis-multibyte-word-graph-print-only
    assert_equal "\x82\x81".b, compat(MAC_JAPANESE, :upcase, "\x82\x81") # shift-jis-string-case-map-ascii-only
  end

  def test_mac_japanese_consistent_charset
    assert MAC_JAPANESE.charset?(:consistent)
    assert MAC_JAPANESE.has?(0x82A0, 'Hiragana', mode: :consistent) # あ
    assert MAC_JAPANESE.has?(0x82A0, 'Alpha', mode: :consistent)
    assert MAC_JAPANESE.has?(0x8140, 'Zs', mode: :consistent) # the ideographic space
    assert_equal [0x8281], MAC_JAPANESE.fold(0x8260, mode: :consistent) # Ａ → ａ
    assert_equal "\x82\x60".b, consistent(MAC_JAPANESE, :upcase, "\x82\x81")
    # 0x00..0x7F are ASCII (not the YEN SIGN of JAPANESE.TXT at 0x5C).
    assert MAC_JAPANESE.has?(0x5C, 'Po', mode: :consistent)
    refute MAC_JAPANESE.has?(0x5C, 'Sc', mode: :consistent)
    # 0x815C and 0x815F as in the table (EM DASH, FULLWIDTH REVERSE SOLIDUS).
    assert MAC_JAPANESE.has?(0x815C, 'Pd', mode: :consistent)
    assert MAC_JAPANESE.has?(0x815F, 'Po', mode: :consistent)
    # The Apple additions with a single character: ① (0x8540), Ⅰ and ⅰ (0x859F, 0x85B3).
    assert MAC_JAPANESE.has?(0x8540, 'No', mode: :consistent)
    assert_equal [0x85B3], MAC_JAPANESE.fold(0x859F, mode: :consistent)
    # The vertical forms (0xEB41..0xED96).
    assert MAC_JAPANESE.has?(0xEC9F, 'Hiragana', mode: :consistent) # ぁ (vertical)
  end

  # The codes mapped to a sequence have the properties of the base character
  # (the first one that is not Apple's transcoding hint), and the case of the
  # sequence (unmappable-codes-by-reason).
  def test_mac_japanese_sequences
    # 0x85AB "XIII" (U+F862 X I I I) and 0x85BF "xiii".
    assert MAC_JAPANESE.has?(0x85AB, 'Lu', mode: :consistent)
    assert MAC_JAPANESE.has?(0x85AB, 'Latin', mode: :consistent)
    assert MAC_JAPANESE.has?(0x85BF, 'Ll', mode: :consistent)
    assert_equal [0x85BF], MAC_JAPANESE.fold(0x85AB, mode: :consistent)
    assert_equal [0x85C0], MAC_JAPANESE.fold(0x85AC, mode: :consistent) # XIV → xiv
    assert_equal [0x85C1], MAC_JAPANESE.fold(0x85AD, mode: :consistent) # XV → xv
    assert_equal [[1, 0x85AB]], MAC_JAPANESE.unfold([0x85BF], mode: :consistent)
    assert_equal [0x85BF], MAC_JAPANESE.fold(0x85BF, mode: :consistent)
    # A cased sequence without a partner in MacJapanese: 0x865D "TB" (no "tb").
    assert MAC_JAPANESE.has?(0x865D, 'Lu', mode: :consistent)
    assert_equal [0x865D], MAC_JAPANESE.fold(0x865D, mode: :consistent)
    # 0x8591 "0." (digit zero full stop), 0x8645 ｍ (square m, the variant tag after it).
    assert MAC_JAPANESE.has?(0x8591, 'Nd', mode: :consistent)
    assert MAC_JAPANESE.has?(0x8645, 'Ll', mode: :consistent)
    # 0x8791 大 with COMBINING ENCLOSING CIRCLE, 0xEB41 the vertical 、.
    assert MAC_JAPANESE.has?(0x8791, 'Han', mode: :consistent)
    assert MAC_JAPANESE.has?(0xEB41, 'Po', mode: :consistent)
    # 0x86D3 the black rightwards arrow (U+21E8 with the variant tag "negative").
    assert MAC_JAPANESE.has?(0x86D3, 'So', mode: :consistent)
  end

  def test_mac_japanese_user_defined_area
    # mac-japanese-user-defined-area-to-private-use: 0xF040..0xFCFC → U+E000..U+E98B.
    assert MAC_JAPANESE.has?(0xF040, 'Co', mode: :consistent)
    assert MAC_JAPANESE.has?(0xFCFC, 'Co', mode: :consistent)
    # A code that the table does not map is unassigned.
    assert MAC_JAPANESE.has?(0x81AD, 'Cn', mode: :consistent)
  end

  # ==========================================================================
  # Emacs-Mule
  # ==========================================================================

  def test_emacs_mule_compat_charset
    # emacs-mule-multibyte-word-graph-print-only
    assert EMACS_MULE.has?(0x92A4A2, 'Word') # あ
    assert EMACS_MULE.has?(0x9DFEFFFF, 'Graph')
    refute EMACS_MULE.has?(0x92A4A2, 'Alpha')
    refute EMACS_MULE.has?(0x81C9, 'Upper') # É
    assert_equal [0x81C9], EMACS_MULE.fold(0x81C9)
    # The Roman part of JIS X 0201 (0x8A) is not ASCII: no fold, no case mapping.
    assert_equal [0x8AC1], EMACS_MULE.fold(0x8AC1)
    assert_equal "\x8A\xE1a".b, compat(EMACS_MULE, :downcase, "\x8A\xE1A")
    assert_equal "\x81\xE9".b, compat(EMACS_MULE, :upcase, "\x81\xE9")
  end

  def test_emacs_mule_slots
    # 0x81: the right-hand part of ISO-8859-1.
    assert_equal [0x81E9], EMACS_MULE.fold(0x81C9, mode: :consistent) # É → é
    assert_equal "\x81\xC9".b, consistent(EMACS_MULE, :upcase, "\x81\xE9")
    assert EMACS_MULE.has?(0x81A0, 'Zs', mode: :consistent) # NO-BREAK SPACE
    # 0x89: the katakana of JIS X 0201 (A1..DF; E0..FE are unassigned).
    assert EMACS_MULE.has?(0x89B1, 'Katakana', mode: :consistent) # ｱ
    assert EMACS_MULE.has?(0x89E0, 'Cn', mode: :consistent)
    # 0x8A: the Roman part of JIS X 0201 (0x5C is YEN SIGN, 0x7E is OVERLINE).
    assert EMACS_MULE.has?(0x8ADC, 'Sc', mode: :consistent)
    assert EMACS_MULE.has?(0x8AFE, 'Po', mode: :consistent)
    # Its letters are the same characters as ASCII: one class of case folding.
    assert_equal [0x61], EMACS_MULE.fold(0x8AC1, mode: :consistent)
    assert_equal [0x61], EMACS_MULE.fold(0x8AE1, mode: :consistent)
    # 0x92: JIS X 0208 (as EUC-JP, with euc-jp-0xa1bd-em-dash).
    assert EMACS_MULE.has?(0x92A4A2, 'Hiragana', mode: :consistent) # あ
    assert EMACS_MULE.has?(0x92A1BD, 'Pd', mode: :consistent) # EM DASH
    assert_equal [0x92A3E1], EMACS_MULE.fold(0x92A3C1, mode: :consistent) # Ａ → ａ
    # 0x94: JIS X 0212.
    assert EMACS_MULE.has?(0x94B0A1, 'Han', mode: :consistent)
    # 0x97: JIS X 0213:2000 plane 1, a sequence (か゚) and an addition of 2004 (俱).
    assert EMACS_MULE.has?(0x97A4F7, 'Hiragana', mode: :consistent)
    assert EMACS_MULE.has?(0x97A9B7, 'Lu', mode: :consistent) # À
    assert EMACS_MULE.has?(0x97AEA1, 'Cn', mode: :consistent) # emacs-mule-jisx0213-plane-1-2000-edition
    # 9D FE: JIS X 0213 plane 2.
    assert EMACS_MULE.has?(0x9DFEA1A1, 'Han', mode: :consistent) # 𠂉
    # 9C F2..F4: the subsets of Unicode of Emacs.
    assert EMACS_MULE.has?(0x9CF2A0A0, 'So', mode: :consistent) # U+2500
    assert EMACS_MULE.has?(0x9CF3A0A0, 'Co', mode: :consistent) # U+E000
    assert EMACS_MULE.has?(0x9CF3F5BF, 'Cn', mode: :consistent) # U+FFFF
    assert EMACS_MULE.has?(0x9CF3F5C0, 'Cn', mode: :consistent) # after max-code
    assert_equal [0x9CF4A8F0], EMACS_MULE.fold(0x9CF4A8A0, mode: :consistent) # U+0400 Ѐ → U+0450 ѐ
    # The slots whose charset components are not connected yet (GB 2312 and so on) are unassigned.
    assert EMACS_MULE.has?(0x91B0A1, 'Cn', mode: :consistent)
    assert EMACS_MULE.has?(0x93B0A1, 'Cn', mode: :consistent)
  end

  # Codes of one cased character in several slots are one class
  # (consistent-charset-case-fold): é of ISO-8859-1 and of JIS X 0212.
  def test_emacs_mule_duplicates
    assert_equal [0x81E9], EMACS_MULE.fold(0x94ABB1, mode: :consistent)
    # Uncased duplicates stay apart: 亜 of JIS X 0208 and of JIS X 0213.
    assert_equal [0x97B0A1], EMACS_MULE.fold(0x97B0A1, mode: :consistent)
  end

  # The replicas have the compat charset of Emacs-Mule (test/encoding/charset_test.rb
  # checks it on Emacs-Mule over every code).
  def test_replicas_keep_the_compat_charset_of_emacs_mule
    %w[Word Graph Print Alpha Upper Lower Punct Space].each do |prop|
      [0x41, 0x5F, 0x81C9, 0x8AC1, 0x92A4A2, 0x9AE0A0, 0x9DFEFFFF].each do |code|
        expected = EMACS_MULE.has?(code, prop)
        assert_equal expected, STATELESS_ISO_2022_JP.has?(code, prop)
        assert_equal expected, STATELESS_ISO_2022_JP_KDDI.has?(code, prop)
      end
    end
    assert_equal [0x61], STATELESS_ISO_2022_JP_KDDI.fold(0x41)
  end

  def test_stateless_iso_2022_jp
    refute STATELESS_ISO_2022_JP.has?(0x92A4A2, 'Hiragana')
    # ASCII and JIS X 0208 (0x92), and JIS X 0208-1978 (0x90) as JIS X 0208
    # (stateless-iso-2022-jp-jisx0208-1978-as-jisx0208).
    assert STATELESS_ISO_2022_JP.has?(0x92A4A2, 'Hiragana', mode: :consistent)
    assert STATELESS_ISO_2022_JP.has?(0x90B0A1, 'Han', mode: :consistent)
    # Ａ and ａ of both are one class (consistent-charset-case-fold).
    fullwidth_a = STATELESS_ISO_2022_JP.fold(0x92A3E1, mode: :consistent)
    [0x90A3C1, 0x90A3E1, 0x92A3C1].each { assert_equal fullwidth_a, STATELESS_ISO_2022_JP.fold(it, mode: :consistent) }
    # The other slots are characters of Emacs-Mule.
    assert STATELESS_ISO_2022_JP.has?(0x81E9, 'Cn', mode: :consistent)
    assert STATELESS_ISO_2022_JP.has?(0x94B0A1, 'Cn', mode: :consistent)
  end

  def test_stateless_iso_2022_jp_kddi
    assert STATELESS_ISO_2022_JP_KDDI.has?(0x92A4A2, 'Word')
    refute STATELESS_ISO_2022_JP_KDDI.charset?(:consistent)
  end
end
