# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../tools/compat_rules'

# Tests of the Traditional Chinese encodings (Big5, CP950, Big5-HKSCS, CP951,
# Big5-UAO, EUC-TW): the compat and consistent charsets, with expected values.
class TraditionalChineseTest < Minitest::Test
  BIG5 = Naraku::Encoding::BIG5
  CP950 = Naraku::Encoding::CP950
  BIG5_HKSCS = Naraku::Encoding::BIG5_HKSCS
  CP951 = Naraku::Encoding::CP951
  BIG5_UAO = Naraku::Encoding::BIG5_UAO
  EUC_TW = Naraku::Encoding::EUC_TW

  # ==========================================================================
  # The schemes (big5-hkscs-uao-lead-bytes)
  # ==========================================================================

  def test_lead_bytes
    # 87 40 is 䏰 of HKSCS: one character in Big5-HKSCS and Big5-UAO, invalid in Big5.
    assert_equal [:valid, 2, 0x8740, 0], BIG5_HKSCS.next_char("\x87\x40".b)
    assert_equal [:valid, 2, 0x8740, 0], BIG5_UAO.next_char("\x87\x40".b)
    assert_equal :invalid, BIG5.next_char("\x87\x40".b).first
    # 81 40 is a character of Big5-UAO only.
    assert_equal [:valid, 2, 0x8140, 0], BIG5_UAO.next_char("\x81\x40".b)
    assert_equal :invalid, BIG5_HKSCS.next_char("\x81\x40".b).first
    assert_equal [:valid, 2, 0xA440, 0], BIG5.next_char("\xA4\x40".b) # 一
  end

  def test_euc_tw_scheme
    assert_equal [:valid, 2, 0xC4A1, 0], EUC_TW.next_char("\xC4\xA1".b) # 一 (plane 1)
    assert_equal [:valid, 4, 0x8EA2A1A1, 0], EUC_TW.next_char("\x8E\xA2\xA1\xA1".b) # 乂 (plane 2)
    assert_equal [:valid, 4, 0x8EB0A1A1, 0], EUC_TW.next_char("\x8E\xB0\xA1\xA1".b) # plane 16
    # Plane 17 (8E B1) is out of EUC-TW.
    assert_equal :invalid, EUC_TW.next_char("\x8E\xB1\xA1\xA1".b).first
  end

  # ==========================================================================
  # The compat charsets (cjk-multibyte-word-graph-print-only)
  # ==========================================================================

  def test_compat_charsets
    [[BIG5, 0xA440], [CP950, 0xA2CF], [BIG5_HKSCS, 0x8740], [CP951, 0x8740], [BIG5_UAO, 0x8140],
     [EUC_TW, 0xC4A1], [EUC_TW, 0x8EA2A1A1]].each do |enc, code|
      message = format('%<name>s %<code>X', name: enc.name, code:)
      %w[Word Graph Print].each { assert enc.has?(code, it), message }
      %w[Alpha Alnum Punct Space Upper Lower].each { refute enc.has?(code, it), message }
    end
    # A multibyte code without a mapping is also word, graph and print.
    assert BIG5.has?(0xA3FE, 'Word')
    assert EUC_TW.has?(0x8EAFFEFE, 'Word')
    # The full-width Latin letters do not fold (ASCII only).
    assert_equal [0xA2CF], BIG5.fold(0xA2CF) # Ａ
    assert_equal [0x61], BIG5.fold(0x41)
    # No Han property in the compat charsets.
    refute BIG5.prop_named?(Naraku::Encoding.prop_lookup('Han'))
  end

  # ==========================================================================
  # The consistent charsets
  # ==========================================================================

  def test_big5_consistent
    assert BIG5.has?(0xA440, 'Han', mode: :consistent) # 一
    assert BIG5.has?(0xA2CF, 'Lu', mode: :consistent) # Ａ
    assert_equal [0xA2E9], BIG5.fold(0xA2CF, mode: :consistent) # Ａ to ａ
    assert BIG5.has?(0xA3E1, 'Sc', mode: :consistent) # € (CP950.TXT)
    # A145 is U+2027 (CP950.TXT), not U+2022 of BIG5.TXT.
    assert BIG5.has?(0xA145, 'Po', mode: :consistent)
    # big5-user-defined-area-c6a1-to-private-use; 0xFA40..0xFEFE is the user-defined area without a mapping (Co).
    assert BIG5.has?(0xC6A1, 'Co', mode: :consistent)
    assert BIG5.has?(0xFA40, 'Co', mode: :consistent)
    # An unassigned code: Cn.
    assert BIG5.has?(0xA3FE, 'Cn', mode: :consistent)
    # The Greek letters fold.
    assert_equal [0xA35C], BIG5.fold(0xA344, mode: :consistent) # Α to α
  end

  def test_cp950_consistent
    # cp950-user-defined-area-to-private-use: every user-defined area of the Big5 structure.
    assert CP950.has?(0xFA40, 'Co', mode: :consistent)
    assert CP950.has?(0xC6A1, 'Co', mode: :consistent)
    assert CP950.has?(0xA440, 'Han', mode: :consistent)
  end

  def test_big5_hkscs_consistent
    assert BIG5_HKSCS.has?(0x8740, 'Han', mode: :consistent) # 䏰 (U+43F0)
    assert BIG5_HKSCS.has?(0x8745, 'Han', mode: :consistent) # U+27267 (out of the BMP)
    # The HKSCS characters of 0xC6A1..0xC8FE: ① (No), not the private use area.
    assert BIG5_HKSCS.has?(0xC6A1, 'No', mode: :consistent)
    # BIG5.TXT for the Big5 part: A145 is U+2022 (Po), A1C3 has no mapping (U+FFFD in BIG5.TXT).
    assert BIG5_HKSCS.has?(0xA145, 'Po', mode: :consistent)
    assert BIG5_HKSCS.has?(0xA1C3, 'Cn', mode: :consistent)
    # HKSCS-2008 additions (missing in Ruby's converter).
    assert BIG5_HKSCS.has?(0x877A, 'Han', mode: :consistent)
    # A code mapped to a sequence (Ê̄): the properties of the base character,
    # and the case of the sequence (Ê̄ 0x8862 folds to ê̄ 0x88A3, which HKSCS has).
    assert BIG5_HKSCS.has?(0x8862, 'Lu', mode: :consistent)
    assert_equal [0x88A3], BIG5_HKSCS.fold(0x8862, mode: :consistent)
    assert_equal [0x88A3], BIG5_HKSCS.fold(0x88A3, mode: :consistent)
    # Ê (0x8866) folds to ê (0x88A7).
    assert_equal [0x88A7], BIG5_HKSCS.fold(0x8866, mode: :consistent)
    # HKSCS-2016: 0x9D73 is U+9FD0 (Ruby's converter: U+4CA4 of HKSCS-2008, big5-hkscs-converter-to-current-hkscs).
    assert BIG5_HKSCS.has?(0x9D73, 'Han', mode: :consistent)
  end

  def test_cp951_consistent
    # cp951-hkscs-2001-in-unicode-3-0: À of HKSCS-2001 (0x8859) is in Unicode 3.0.
    assert CP951.has?(0x8859, 'Lu', mode: :consistent)
    assert_equal [0x886A], CP951.fold(0x8859, mode: :consistent) # À to à
    # 䏰 (U+43F0, HKSCS-2004) and 𧉧 (U+27267, out of the BMP) stay in the private use area.
    assert CP951.has?(0x8740, 'Co', mode: :consistent)
    assert CP951.has?(0x8745, 'Co', mode: :consistent)
    # The user-defined area of CP950 in the Big5-HKSCS structure.
    assert CP951.has?(0x8E40, 'Co', mode: :consistent)
    assert CP951.has?(0xA440, 'Han', mode: :consistent)
  end

  def test_big5_uao_consistent
    assert BIG5_UAO.has?(0x8140, 'Han', mode: :consistent) # 丗 (U+4E17)
    # Big5-UAO 2.50: U+2776 (No; Ruby's converter: U+278A of 2.41, big5-uao-converter-to-2-50).
    assert BIG5_UAO.has?(0x9841, 'No', mode: :consistent)
  end

  def test_euc_tw_consistent
    # Plane 1 in its two forms.
    assert EUC_TW.has?(0xC4A1, 'Han', mode: :consistent)
    assert EUC_TW.has?(0x8EA1C4A1, 'Han', mode: :consistent)
    assert EUC_TW.has?(0x8EA2A1A1, 'Han', mode: :consistent)
    # The full-width Latin letters of plane 1 (1-2421 is ０; 1-2441 is Ａ): Ａ folds to ａ.
    assert EUC_TW.has?(0xA4C1, 'Lu', mode: :consistent)
    assert_equal [0xA4DB], EUC_TW.fold(0xA4C1, mode: :consistent)
    # The two forms of the same cased character are one class (consistent-charset-case-fold).
    assert_equal [0xA4DB], EUC_TW.fold(0x8EA1A4C1, mode: :consistent)
    # euc-tw-characters-not-in-unicode: the characters that the open data maps
    # to the supplementary private use area have their properties directly.
    # A component of plane 1 (1-2B22, U+F6001 in the open data): So, Han, as the Kangxi radicals.
    [0xABA2, 0x8EA1ABA2].each do |code|
      assert EUC_TW.has?(code, 'So', mode: :consistent)
      assert EUC_TW.has?(code, 'Han', mode: :consistent)
      assert EUC_TW.has?(code, 'Assigned', mode: :consistent)
      refute EUC_TW.has?(code, 'Co', mode: :consistent)
      refute EUC_TW.has?(code, 'Radical', mode: :consistent)
    end
    # An ideograph with a radical (11-2E38, U+FFD5F in the open data): Lo, Han, Ideographic.
    code = 0x8EABAEB8
    %w[Lo Han Ideographic Alpha Word Graph Print Assigned].each { assert EUC_TW.has?(code, it, mode: :consistent), it }
    %w[Co Cn Unified_Ideograph Punct].each { refute EUC_TW.has?(code, it, mode: :consistent), it }
    # 1-234F (U+FE270 in the open data) is decided by no rule: it stays in the private use area.
    assert EUC_TW.has?(0xA3CF, 'Co', mode: :consistent)
    # The ranges of a property agree with has? on these codes.
    %w[Han Lo So Co Cn Ideographic].each do |name|
      ranges = EUC_TW.prop_ranges(Naraku::Encoding.prop_lookup(name), mode: :consistent)
      [0xABA2, 0x8EA1ABA2, code, 0xA3CF, 0xC4A1, 0xFEFE].each do |c|
        assert_equal EUC_TW.has?(c, name, mode: :consistent), ranges.any? { it.cover?(c) }, format('%<name>s %<c>X', name:, c:)
      end
    end
    # An empty position.
    assert EUC_TW.has?(0xFEFE, 'Cn', mode: :consistent)
  end

  # ==========================================================================
  # The tables and the rules (tools/compat/traditional_chinese.rb)
  # ==========================================================================

  def test_tables
    big5 = CompatRules.charset('big5')
    cp950 = CompatRules.charset('cp950')
    hkscs = CompatRules.charset('big5_hkscs')
    uao = CompatRules.charset('big5_uao')
    # Big5 is CP950 in its Big5 part (A140..F9FE).
    big5.unicode.each { |code, u| assert_equal u, cp950.unicode[code], format('%X', code) }
    assert_equal 0xF6B1, big5.unicode[0xC6A1]
    assert_equal 0xF848, big5.unicode[0xC8FE]
    assert_nil big5.unicode[0xFA40]
    assert_equal 0xE000, cp950.unicode[0xFA40]
    # HKSCS: 5,009 characters of HKSCS-2008 with a Big5 code (5,005 in the open data, and 4 sequences).
    assert_equal 4, hkscs.sequences.size
    assert_equal 0x43F0, hkscs.unicode[0x8740]
    assert_equal 0x2460, hkscs.unicode[0xC6A1]
    assert_equal 0xFFED, hkscs.unicode[0xF9FE]
    assert_nil hkscs.unicode[0xC6CF] # a kana of BIG5.TXT that HKSCS does not define
    assert_equal([0x270F0, 0x2A3ED, 0x9FD0], [0x8FA8, 0x91B5, 0x9D73].map { hkscs.unicode[it] })
    cp951 = CompatRules.charset('cp951')
    assert_equal 0x00C0, cp951.unicode[0x8859]
    assert_equal 0xF266, cp951.unicode[0x8740]
    assert_equal 0xE311, cp951.unicode[0x8E40]
    assert_equal([0x3D1D, 0x4CA4, 0x47B6, 0xF7EA], [0x91B5, 0x9D73, 0x9EE5, 0xC87E].map { cp951.unicode[it] })
    # Big5-UAO maps every code of its structure.
    assert_equal uao.codes.size, uao.unicode.size
    assert_equal 0x2776, uao.unicode[0x9841]
  end

  def test_euc_tw_tables
    euc_tw = CompatRules.charset('euc_tw')
    plane1 = euc_tw.unicode.select { |code, _| code.between?(0xA1A1, 0xFEFE) }
    # The two forms of plane 1 agree.
    plane1.each { |code, u| assert_equal u, euc_tw.unicode[0x8EA10000 | code] }
    # The planes 17 and above are not in EUC-TW.
    assert(euc_tw.unicode.keys.none? { it > 0x8EB0FEFE })
    assert_equal 0x4E00, euc_tw.unicode[0xC4A1]
    assert_equal 0x4E42, euc_tw.unicode[0x8EA2A1A1]
    # The characters not in Unicode yet (planes 1..16; plane 1 in two forms):
    # 16,640 ideographs and 504 components (1-234F and 1-2575 stay in the private use area).
    assert_equal({ 'han-ideograph' => 16_640, 'han-component' => 504 * 2 }, euc_tw.direct_props.values.tally)
    assert_equal 0xFE270, euc_tw.unicode[0xA3CF]
  end
end
