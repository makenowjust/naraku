# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../tools/lib/compat_rules'

class SimplifiedChineseTest < Minitest::Test
  # GB18030 maps 2,149 more two-byte codes: the user-defined areas and the
  # characters it added.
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

  # In GB 18030-2005, the 18 codes are in the private use area.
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
