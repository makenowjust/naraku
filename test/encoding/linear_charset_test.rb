# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the linear ranges of the mapped charsets (the four-byte codes of
# GB18030, gb18030-2022), on a hand-written charset (`TEST_LINEAR`: ASCII,
# 0x8140 = U+4E02, and the ranges of the indexes 0..35 = U+0080.., 36..37 =
# U+00A5.., 38..44 = U+00A9.. and 189000..1237575 = U+10000..U+10FFFF, and
# the exception 50 = U+0130 out of the ranges).
class LinearCharsetTest < Minitest::Test
  ENC = Naraku::Encoding::TEST_LINEAR

  def has?(code, prop) = ENC.has?(code, prop, mode: :consistent)

  def test_codes_to_unicode
    assert has?(0x81308130, 'Cc') # index 0: U+0080
    assert has?(0x81308436, 'Sc') # index 36: U+00A5 ¥
    assert has?(0x81308437, 'So') # index 37: U+00A6 ¦
    assert has?(0x81308438, 'So') # index 38: U+00A9 ©
    assert has?(0x9030E734, 'Lu') # index 190024: U+10400 𐐀
    assert has?(0x8140, 'Han')
    assert has?(0x41, 'Lu')
  end

  def test_codes_out_of_the_ranges_are_unassigned
    assert has?(0x81308535, 'Cn') # index 45
    assert has?(0xE3329A35, 'Cn') # index 1237575: U+10FFFF (a noncharacter)
    assert has?(0xE3329A36, 'Cn') # index 1237576: beyond U+10FFFF
    assert has?(0xFE39FE39, 'Cn') # the last four-byte code
    refute has?(0x81308535, 'Assigned')
  end

  def test_exception_out_of_the_ranges
    assert has?(0x81308630, 'Lu') # index 50: U+0130 İ
    assert has?(0x81308539, 'Cn') # index 49
    assert has?(0x81308631, 'Cn') # index 51
    # Unicode to the code: the Turkic upcase of i is İ (four bytes from one,
    # beyond nk_encoding_case_map_bound, so with a larger cap).
    _, out, error, = ENC.case_map(:upcase, 'i'.b, :turkic, cap: 8, mode: :consistent)
    assert_equal ["\x81\x30\x86\x30".b, 0], [out, error]
    assert_includes ENC.prop_ranges('Lu', mode: :consistent), 0x81308630..0x81308630
    cn = ENC.prop_ranges('Cn', mode: :consistent)
    refute(cn.any? { it.cover?(0x81308630) })
    assert(cn.any? { it.cover?(0x81308539) })
    assert(cn.any? { it.cover?(0x81308631) })
  end

  def test_case_map_through_the_ranges
    # U+10400 𐐀 (index 190024) <-> U+10428 𐐨 (index 190064): both directions of the ranges.
    read, out, error, = ENC.case_map(:downcase, "\x90\x30\xE7\x34".b, mode: :consistent)
    assert_equal [4, "\x90\x30\xEB\x34".b, 0], [read, out, error]
    _, out, = ENC.case_map(:upcase, "\x90\x30\xEB\x34".b, mode: :consistent)
    assert_equal "\x90\x30\xE7\x34".b, out
  end

  def test_prop_ranges
    lu = ENC.prop_ranges('Lu', mode: :consistent)
    assert_equal 0x41..0x5A, lu.first
    assert(lu.any? { it.cover?(0x9030E734) })
    refute(lu.any? { it.cover?(0x9030EB34) })
    sc = ENC.prop_ranges('Sc', mode: :consistent)
    # ¢ £ (indexes 34, 35 of the first range) and ¥ (index 36, the second) in one interval.
    assert_includes sc, 0x81308434..0x81308436
    # The unassigned four-byte codes: the gap after index 44, and after U+10FFFF.
    cn = ENC.prop_ranges('Cn', mode: :consistent)
    assert(cn.any? { it.cover?(0x81308535) })
    assert_equal 0xFE39FE39, cn.last.end
    # Every range agrees with has? at its ends.
    { 'Lu' => lu, 'Sc' => sc, 'Cn' => cn }.each do |prop, ranges|
      ranges.each { |r| assert has?(r.begin, prop) && has?(r.end, prop), "#{prop}: #{format('%X..%X', r.begin, r.end)}" }
    end
  end
end
