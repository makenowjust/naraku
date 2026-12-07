# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../tools/lib/compat_rules'

class TraditionalChineseTest < Minitest::Test
  def test_tables
    big5 = CompatRules.charset('big5')
    cp950 = CompatRules.charset('cp950')
    hkscs = CompatRules.charset('big5_hkscs')
    uao = CompatRules.charset('big5_uao')
    big5.unicode.each { |code, u| assert_equal u, cp950.unicode[code], format('%X', code) }
    assert_equal 0xF6B1, big5.unicode[0xC6A1]
    assert_equal 0xF848, big5.unicode[0xC8FE]
    assert_nil big5.unicode[0xFA40]
    assert_equal 0xE000, cp950.unicode[0xFA40]
    # 5,009 characters of HKSCS-2008 with a Big5 code: 5,005 in the open data, and 4 sequences.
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
    assert_equal uao.codes.size, uao.unicode.size
    assert_equal 0x2776, uao.unicode[0x9841]
  end

  def test_euc_tw_tables
    euc_tw = CompatRules.charset('euc_tw')
    plane1 = euc_tw.unicode.select { |code, _| code.between?(0xA1A1, 0xFEFE) }
    plane1.each { |code, u| assert_equal u, euc_tw.unicode[0x8EA10000 | code] }
    assert(euc_tw.unicode.keys.none? { it > 0x8EB0FEFE })
    assert_equal 0x4E00, euc_tw.unicode[0xC4A1]
    assert_equal 0x4E42, euc_tw.unicode[0x8EA2A1A1]
    # The characters not in Unicode yet; plane 1 in two forms.
    assert_equal({ 'han-ideograph' => 16_640, 'han-component' => 504 * 2 }, euc_tw.direct_props.values.tally)
    assert_equal 0xFE270, euc_tw.unicode[0xA3CF]
  end
end
