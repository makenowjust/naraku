# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../tools/compat_rules'

# Tests of the Simplified Chinese encodings (GB2312, GB12345, GBK, GB18030):
# the compat and consistent charsets, with expected values.
class SimplifiedChineseTest < Minitest::Test
  GB2312 = Naraku::Encoding::GB2312
  GB12345 = Naraku::Encoding::GB12345
  GBK = Naraku::Encoding::GBK
  GB18030 = Naraku::Encoding::GB18030

  def has?(enc, code, prop) = enc.has?(code, prop, mode: :consistent)

  # ==========================================================================
  # The compat charsets (cjk-multibyte-word-graph-print-only)
  # ==========================================================================

  def test_compat_multibyte_word_graph_print_only
    [[GB2312, 0xB0A1], [GB12345, 0xB0A1], [GBK, 0x8140], [GB18030, 0x8140]].each do |enc, han|
      assert enc.has?(han, 'Word'), enc.name
      assert enc.has?(han, 'Print'), enc.name
      refute enc.has?(han, 'Alpha'), enc.name
      refute enc.has?(han, 'Han'), enc.name
      # Ａ does not fold, and only ASCII changes case.
      assert_equal [0xA3C1], enc.fold(0xA3C1), enc.name
      assert_equal "\xA3\xE1a".b, enc.case_map(:downcase, "\xA3\xE1A".b)[1], enc.name
    end
    # GBK's single byte 0x80 has no property.
    refute GBK.has?(0x80, 'Word')
    refute GBK.has?(0x80, 'Print')
    # The four-byte codes of GB18030, mapped or not, are multibyte characters.
    [0x81308130, 0x8431A439, 0x8431A530, 0x9030E734, 0xFE39FE39].each do |code|
      assert GB18030.has?(code, 'Word'), format('%X', code)
      refute GB18030.has?(code, 'Upper'), format('%X', code)
    end
    assert_equal [0x9030E734], GB18030.fold(0x9030E734) # 𐐀
  end

  # ==========================================================================
  # GB2312 and GB12345
  # ==========================================================================

  def test_gb2312_consistent
    assert has?(GB2312, 0xB0A1, 'Han') # 啊
    assert has?(GB2312, 0xA4A2, 'Hiragana') # あ
    # The alignments to Ruby's converter: MIDDLE DOT and EM DASH.
    assert has?(GB2312, 0xA1A4, 'Po') # U+00B7 (gb2312-0xa1a4-middle-dot)
    refute has?(GB2312, 0xA1A4, 'Katakana') # not U+30FB
    assert has?(GB2312, 0xA1AA, 'Pd') # U+2014 (gb2312-0xa1aa-em-dash)
    # Greek and full-width letters fold.
    assert_equal [0xA6C1], GB2312.fold(0xA6A1, mode: :consistent) # Α -> α
    assert_equal [0xA3E1], GB2312.fold(0xA3C1, mode: :consistent) # Ａ -> ａ
    assert_equal "\xA3\xC1".b, GB2312.case_map(:upcase, "\xA3\xE1".b, mode: :consistent)[1]
    # The user-defined areas (the rows 10..15 and 88..94) are Co; the other unmapped codes are Cn.
    assert has?(GB2312, 0xAAA1, 'Co')
    assert has?(GB2312, 0xFEFE, 'Co')
    assert has?(GB2312, 0xA2AB, 'Cn') # an empty cell of the row 2
    assert has?(GB2312, 0xA2A1, 'Cn') # ⅰ of GBK (character-of-another-encoding)
  end

  def test_gb12345_consistent
    assert has?(GB12345, 0xB0A1, 'Han')
    assert has?(GB12345, 0xA1AC, 'Po') # U+2016 (gb12345-0xa1ac-double-vertical-line)
    refute has?(GB12345, 0xA1AC, 'Sm') # not U+2225
    # Its characters of the rows 88 and 89 (traditional forms), and the user-defined rows.
    assert has?(GB12345, 0xF8A1, 'Han')
    assert has?(GB12345, 0xFAA1, 'Co')
    assert has?(GB12345, 0xAFFE, 'Co')
  end

  # ==========================================================================
  # GBK
  # ==========================================================================

  def test_gbk_consistent
    assert has?(GBK, 0x80, 'Sc') # €
    assert has?(GBK, 0x8140, 'Han') # 丂
    assert has?(GBK, 0xA1A4, 'Po') # U+00B7
    # The user-defined areas 1, 2 and 3 are Co.
    [0xAAA1, 0xAFFE, 0xF8A1, 0xFEFE, 0xA140, 0xA7A0].each { assert has?(GBK, it, 'Co'), format('%X', it) }
    # Codes that only GB18030 maps (character-of-another-encoding) are Cn.
    assert has?(GBK, 0xA2E3, 'Cn') # € in GB18030
    assert has?(GBK, 0xA6D9, 'Cn') # ︐ in GB18030
    assert has?(GBK, 0xA2AB, 'Cn')
    assert has?(GBK, 0xFE50, 'Cn') # between the user-defined areas (a CJK radical in GB18030)
    # Ⅰ and ⅰ fold (both in GBK).
    assert_equal [0xA2A1], GBK.fold(0xA2F1, mode: :consistent)
  end

  # GBK (CP936.TXT, as Ruby's GBK converter) is a separate charset from
  # GB18030: every code mapped by GBK has the same character in GB18030, which
  # maps 2,149 more two-byte codes (the user-defined areas and the characters
  # GB18030 added).
  def test_gbk_is_a_subset_of_gb18030
    gbk = CompatRules.charset('gbk')
    gb18030 = CompatRules.charset('gb18030')
    gbk.unicode.each do |code, u|
      next if code == 0x80 # a single byte of GBK only

      assert_equal u, gb18030.unicode[code], format('%X', code)
    end
    two_byte = gb18030.unicode.keys.count { it.between?(0x8140, 0xFEFE) }
    assert_equal 2149, two_byte - gbk.unicode.keys.count { it > 0xFF }
  end

  # ==========================================================================
  # GB18030 (gb18030-2022)
  # ==========================================================================

  def test_gb18030_two_byte
    assert has?(GB18030, 0x8140, 'Han')
    assert has?(GB18030, 0xA2E3, 'Sc') # €
    # The 18 codes changed by GB 18030-2022 (L2/23-003): Unicode characters, not the private use area.
    assert has?(GB18030, 0xA6D9, 'Po') # U+FE10 ︐
    assert has?(GB18030, 0xFE59, 'Han') # U+9FB4
    refute has?(GB18030, 0xA6D9, 'Co')
    # GB 18030-2005: 0xA8BC is ḿ (Ruby's converter has U+E7C7 of GB 18030-2000).
    assert has?(GB18030, 0xA8BC, 'Ll')
    # 0xA3A0 is U+E5E5 (gb18030-0xa3a0-private-use), and the user-defined areas map to the private use area.
    assert has?(GB18030, 0xA3A0, 'Co')
    assert has?(GB18030, 0xAAA1, 'Co')
    refute has?(GB18030, 0x80, 'Any') # not a character of GB18030
  end

  def test_gb18030_four_byte
    assert has?(GB18030, 0x81308130, 'Cc') # U+0080
    assert has?(GB18030, 0x81308437, 'So') # U+00A6 ¦
    assert has?(GB18030, 0x81308B38, 'Lu') # U+0100 Ā
    assert has?(GB18030, 0x9030E734, 'Lu') # U+10400 𐐀
    assert has?(GB18030, 0x9439FC36, 'So') # U+1F600 😀
    # The four-byte forms of the 18 characters still map to them (L2/23-003).
    assert has?(GB18030, 0x84318236, 'Po') # U+FE10
    assert has?(GB18030, 0x82359037, 'Han') # U+9FB4
    # The pointer 7457 (0x8135F437) is U+E7C7 (GB 18030-2005), an exception of the linear ranges.
    assert has?(GB18030, 0x8135F437, 'Co')
    refute has?(GB18030, 0x8135F437, 'Cn')
    assert(GB18030.prop_ranges('Co', mode: :consistent).any? { it.cover?(0x8135F437) })
    refute(GB18030.prop_ranges('Cn', mode: :consistent).any? { it.cover?(0x8135F437) })
    # Its neighbors: U+1E3E and U+1E40.
    assert has?(GB18030, 0x8135F436, 'Lu') # Ḿ
    assert has?(GB18030, 0x8135F438, 'Lu') # Ṁ
    # The pointers without a mapping: between the BMP and the supplementary planes, and after U+10FFFF.
    assert has?(GB18030, 0x8431A530, 'Cn')
    assert has?(GB18030, 0xE3329A36, 'Cn')
    assert has?(GB18030, 0xFE39FE39, 'Cn')
  end

  def test_gb18030_case_fold_across_two_and_four_bytes
    # Ā (four bytes) folds to ā (two bytes); Ⅺ (two bytes) to ⅺ (four bytes).
    assert_equal [0xA8A1], GB18030.fold(0x81308B38, mode: :consistent)
    assert_equal [0x8136C530], GB18030.fold(0xA2FB, mode: :consistent)
    assert_equal [[1, 0x81308B38]], GB18030.unfold([0xA8A1], mode: :consistent)
    # Both in the four-byte area: 𐐀 -> 𐐨, and Ḿ -> ḿ (0xA8BC).
    assert_equal [0x9030EB34], GB18030.fold(0x9030E734, mode: :consistent)
    assert_equal [0xA8BC], GB18030.fold(0x8135F436, mode: :consistent)
    # The case mapping goes both ways.
    assert_equal "\x81\x30\x8B\x38".b, GB18030.case_map(:upcase, "\xA8\xA1".b, mode: :consistent)[1]
    assert_equal "\x81\x36\xC5\x30".b, GB18030.case_map(:downcase, "\xA2\xFB".b, mode: :consistent)[1]
  end

  def test_gb18030_prop_ranges
    lu = GB18030.prop_ranges('Lu', mode: :consistent)
    assert(lu.any? { it.cover?(0x81308B38) }) # Ā
    assert(lu.any? { it.cover?(0xA6A1) }) # Α
    refute(lu.any? { it.cover?(0xA8A1) }) # ā
    lu.each { |r| assert has?(GB18030, r.begin, 'Lu') && has?(GB18030, r.end, 'Lu'), format('%X..%X', r.begin, r.end) }
  end

  # The charset component of GB 18030-2005 (gb18030-2022): the 18 codes are in
  # the private use area, the rest is the same as 2022.
  def test_gb18030_2005_component
    c2005 = CompatRules.charset('gb18030_2005')
    c2022 = CompatRules.charset('gb18030')
    changed = c2022.codes.reject { c2005.unicode[it] == c2022.unicode[it] }
    assert_equal 18, changed.size
    assert_equal 0xE78D, c2005.unicode[0xA6D9]
    assert_equal 0xFE10, c2022.unicode[0xA6D9]
    assert_equal 0xE864, c2005.unicode[0xFEA0]
    assert_equal 0xFE10, c2005.unicode[0x84318236]
    assert_equal 0xE7C7, c2005.unicode[0x8135F437]
  end
end
