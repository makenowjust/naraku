# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../tools/lib/compat_rules'

# Tests of the case mapping of the compat charsets against the fixed tables
# made by their specification (`tools/lib/compat_rules.rb`; not compared with
# Ruby's behavior). The expected values written by hand are in
# test/cases/case_map.txt, and the invariants in test/c/case_map_invariants.c
# and test/c/charset_invariants.c (`rake test:c`).
class CaseMapTest < Minitest::Test
  ISO_8859_1 = Naraku::Encoding::ISO_8859_1
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  US_ASCII = Naraku::Encoding::US_ASCII

  # The compat charsets and an encoding of each (add yours in the section of your family).
  COMPAT = {
    'ascii' => US_ASCII,
    'iso_8859_1' => ISO_8859_1,
    # ---- Japanese
    'shift_jis' => SHIFT_JIS,
    'euc_jp' => Naraku::Encoding::EUC_JP,
    'windows_31j' => Naraku::Encoding::WINDOWS_31J,
    # ---- Korean
    'euc_kr' => Naraku::Encoding::EUC_KR,
    'cp949' => Naraku::Encoding::CP949,

    # ---- Simplified Chinese
    'gb2312' => Naraku::Encoding::GB2312,
    'gb12345' => Naraku::Encoding::GB12345,
    'gbk' => Naraku::Encoding::GBK,
    'gb18030' => Naraku::Encoding::GB18030,

    # ---- Traditional Chinese
    'big5' => Naraku::Encoding::BIG5,
    'big5_hkscs' => Naraku::Encoding::BIG5_HKSCS,
    'big5_uao' => Naraku::Encoding::BIG5_UAO,
    'euc_tw' => Naraku::Encoding::EUC_TW,

    # ---- Special
    'emacs_mule' => Naraku::Encoding::EMACS_MULE,

    # ---- Single-byte
    'iso_8859_2' => Naraku::Encoding::ISO_8859_2,
    'iso_8859_3' => Naraku::Encoding::ISO_8859_3,
    'iso_8859_4' => Naraku::Encoding::ISO_8859_4,
    'iso_8859_5' => Naraku::Encoding::ISO_8859_5,
    'iso_8859_6' => Naraku::Encoding::ISO_8859_6,
    'iso_8859_7' => Naraku::Encoding::ISO_8859_7,
    'iso_8859_8' => Naraku::Encoding::ISO_8859_8,
    'iso_8859_9' => Naraku::Encoding::ISO_8859_9,
    'iso_8859_10' => Naraku::Encoding::ISO_8859_10,
    'iso_8859_11' => Naraku::Encoding::ISO_8859_11,
    'iso_8859_13' => Naraku::Encoding::ISO_8859_13,
    'iso_8859_14' => Naraku::Encoding::ISO_8859_14,
    'iso_8859_15' => Naraku::Encoding::ISO_8859_15,
    'iso_8859_16' => Naraku::Encoding::ISO_8859_16,
    'koi8_r' => Naraku::Encoding::KOI8_R,
    'koi8_u' => Naraku::Encoding::KOI8_U,
    'windows_1250' => Naraku::Encoding::WINDOWS_1250,
    'windows_1251' => Naraku::Encoding::WINDOWS_1251,
    'windows_1252' => Naraku::Encoding::WINDOWS_1252,
    'windows_1253' => Naraku::Encoding::WINDOWS_1253,
    'windows_1254' => Naraku::Encoding::WINDOWS_1254,
    'windows_1255' => Naraku::Encoding::WINDOWS_1255,
    'windows_1256' => Naraku::Encoding::WINDOWS_1256,
    'windows_1257' => Naraku::Encoding::WINDOWS_1257,
    'windows_874' => Naraku::Encoding::WINDOWS_874,

  }.freeze

  # A capacity that a String cannot have (also a negative one) is refused.
  def test_case_map_capacity
    assert_equal [3, 'ABC'.b, 0, true], US_ASCII.case_map(:upcase, 'abc', cap: 3).take(4)
    assert_raises(ArgumentError) { US_ASCII.case_map(:upcase, 'abc', cap: -1) }
  end

  COMPAT.each do |name, enc|
    define_method(:"test_compat_case_maps_are_the_rules_#{name}") do
      _, table = CompatRules.build(name, Unicode::VERSION)
      maps = table.maps.to_h { [[it.op, it.option, it.code], it.to] }
      NarakuTestCodes.sample(CompatRules.charset(name).codes).each do |code|
        CompatRules::CASE_MAP_OPS.each do |op|
          CompatRules::CASE_MAP_OPTIONS.each do |option|
            options = option == 'none' ? [] : [option.to_sym]
            expected = maps.fetch([op, option, code], [code])
            assert_equal expected, enc.case_map_code(op.to_sym, code, *options), "#{name} #{op} #{option} #{code.to_s(16)}"
          end
        end
      end
    end
  end
end
