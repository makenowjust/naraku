# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../tools/lib/compat_rules'

# Tests of the compat charsets (`include/naraku/encoding.h`) against their
# specification: the correct data (the UCD and the original mapping tables)
# with the quirk rules (`tools/lib/compat_rules.rb`). Every quirk must have an
# effect, and the charsets in C must be what the rules make. Nothing is
# compared with Ruby. The expected values written by hand are in
# test/cases/charset.txt, and the invariants in test/c/charset_invariants.c
# (`rake test:c`).
class CharsetTest < Minitest::Test
  ASCII_8BIT = Naraku::Encoding::ASCII_8BIT
  US_ASCII = Naraku::Encoding::US_ASCII
  ISO_8859_1 = Naraku::Encoding::ISO_8859_1
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  EUC_JP = Naraku::Encoding::EUC_JP
  WINDOWS_31J = Naraku::Encoding::WINDOWS_31J

  # The compat charsets and the encodings using them (add yours in the section of your family).
  COMPAT = {
    'ascii' => [ASCII_8BIT, US_ASCII],
    'iso_8859_1' => [ISO_8859_1],
    # ---- Japanese
    'shift_jis' => [SHIFT_JIS],
    'euc_jp' => [EUC_JP],
    'windows_31j' => [WINDOWS_31J],
    # ---- Korean
    'euc_kr' => [Naraku::Encoding::EUC_KR],
    'cp949' => [Naraku::Encoding::CP949],

    # ---- Simplified Chinese
    'gb2312' => [Naraku::Encoding::GB2312],
    'gb12345' => [Naraku::Encoding::GB12345],
    'gbk' => [Naraku::Encoding::GBK],
    'gb18030' => [Naraku::Encoding::GB18030],

    # ---- Traditional Chinese
    'big5' => [Naraku::Encoding::BIG5, Naraku::Encoding::CP950],
    'big5_hkscs' => [Naraku::Encoding::BIG5_HKSCS, Naraku::Encoding::CP951],
    'big5_uao' => [Naraku::Encoding::BIG5_UAO],
    'euc_tw' => [Naraku::Encoding::EUC_TW],

    # ---- Special
    'emacs_mule' => [Naraku::Encoding::EMACS_MULE],

    # ---- Single-byte
    'iso_8859_2' => [Naraku::Encoding::ISO_8859_2],
    'iso_8859_3' => [Naraku::Encoding::ISO_8859_3],
    'iso_8859_4' => [Naraku::Encoding::ISO_8859_4],
    'iso_8859_5' => [Naraku::Encoding::ISO_8859_5],
    'iso_8859_6' => [Naraku::Encoding::ISO_8859_6],
    'iso_8859_7' => [Naraku::Encoding::ISO_8859_7],
    'iso_8859_8' => [Naraku::Encoding::ISO_8859_8],
    'iso_8859_9' => [Naraku::Encoding::ISO_8859_9],
    'iso_8859_10' => [Naraku::Encoding::ISO_8859_10],
    'iso_8859_11' => [Naraku::Encoding::ISO_8859_11, Naraku::Encoding::TIS_620],
    'iso_8859_13' => [Naraku::Encoding::ISO_8859_13],
    'iso_8859_14' => [Naraku::Encoding::ISO_8859_14],
    'iso_8859_15' => [Naraku::Encoding::ISO_8859_15],
    'iso_8859_16' => [Naraku::Encoding::ISO_8859_16],
    'koi8_r' => [Naraku::Encoding::KOI8_R],
    'koi8_u' => [Naraku::Encoding::KOI8_U],
    'windows_1250' => [Naraku::Encoding::WINDOWS_1250],
    'windows_1251' => [Naraku::Encoding::WINDOWS_1251],
    'windows_1252' => [Naraku::Encoding::WINDOWS_1252],
    'windows_1253' => [Naraku::Encoding::WINDOWS_1253],
    'windows_1254' => [Naraku::Encoding::WINDOWS_1254],
    'windows_1255' => [Naraku::Encoding::WINDOWS_1255],
    'windows_1256' => [Naraku::Encoding::WINDOWS_1256],
    'windows_1257' => [Naraku::Encoding::WINDOWS_1257],
    'windows_874' => [Naraku::Encoding::WINDOWS_874],

  }.freeze

  def char_prop(name) = Naraku::Encoding.prop_lookup(name)

  # ==========================================================================
  # The compat charsets and their specification
  # ==========================================================================

  UNICODE_VERSION = Unicode::VERSION

  # Whether the sorted and disjoint `ranges` contain `code`.
  def member?(ranges, code)
    range = ranges.bsearch { |_, b| b >= code }
    !range.nil? && range[0] <= code
  end

  # The CJK compat charsets answer the ctypes of the codes above 0xFF from one
  # interval (and a table of bytes for the others): the same as the ranges of
  # the properties, also for the codes that are not listed characters.
  #
  # The tests of the charsets are a test per charset, so that a parallel run
  # spreads them over its processes.
  COMPAT.each do |name, encodings|
    define_method(:"test_compat_multibyte_ctypes_by_interval_#{name}") do
      table, = CompatRules.build(name, UNICODE_VERSION)
      probes = [0x100, 0x41A1, 0xA1A0, 0xA1FF, 0xB0A0, 0xB0A1, 0xC9A1, 0xFEFE, 0xFF41, 0xFFFF, 0x10000, 0x8130813A,
                0x81308130, 0x8431A439, 0x95328236, 0xFE39FE39, 0xFE39FE3A, 0x8EA1A1A1, 0xFFFFFFFF]
      encodings.each do |enc|
        table.props.each do |prop|
          probes.each do |code|
            assert_equal member?(prop.ranges, code), enc.has?(code, prop.name), format('%s: %s %X', enc.name, prop.name, code)
          end
        end
      end
    end
  end

  # Whether `\p{NAME}` may name a property in a pattern in the encoding (an
  # ASCII-compatible one).
  def char_prop_name_allowed?(enc, name)
    Naraku::Internal.lookup_prop_name(enc.c_encoding, Naraku::C::CHARSET_COMPAT, false, false, name)
    true
  rescue Naraku::C::Error
    false
  end

  COMPAT.each do |name, encodings|
    define_method(:"test_compat_charsets_are_the_rules_#{name}") do
      table, = CompatRules.build(name, UNICODE_VERSION)
      codes = NarakuTestCodes.sample(CompatRules.charset(name).codes)
      folds = table.folds.to_h { [[it.code, it.full_only], it.to] }
      simple = Naraku::CaseFold.new(kind: :simple)
      encodings.each do |enc|
        table.props.each do |prop|
          message = "#{enc.name}: #{prop.constant_name}"
          assert_equal :static, enc.prop_kind(char_prop(prop.name)), message
          # A pattern may name every property of a compat charset but XPosixPunct.
          assert_equal prop.constant_name != 'XPOSIXPUNCT', char_prop_name_allowed?(enc, prop.name), message
          codes.each do |code|
            assert_equal member?(prop.ranges, code), enc.has?(code, prop.name), "#{message} #{code.to_s(16)}"
          end
        end

        codes.each do |code|
          assert_equal folds.fetch([code, false], [code]), enc.fold(code, case_fold: simple), "#{enc.name}: simple fold #{code.to_s(16)}"
          expected_full = folds[[code, true]] || folds.fetch([code, false], [code])
          assert_equal expected_full, enc.fold(code), "#{enc.name}: full fold #{code.to_s(16)}"
        end
      end
    end
  end

  # Every quirk changes the charset from the correct data, so that a quirk
  # without an effect (e.g. after a change of the correct data) is found.
  COMPAT.each_key do |name|
    all = CompatRules.quirks_for(name).map(&:id)
    all.each do |id|
      define_method(:"test_every_quirk_has_an_effect_#{name}_#{id}") do
        with = CompatRules.build(name, UNICODE_VERSION)
        without = CompatRules.build(name, UNICODE_VERSION, quirks: all - [id])
        refute_equal with.map(&:to_h), without.map(&:to_h), "#{name}: #{id} has no effect"
      end
    end
  end

  # With no quirk, a compat charset is the correct data: e.g. Shift_JIS has
  # the Unicode properties of the mapped characters.
  def test_correct_data_without_quirks
    table, case_maps = CompatRules.build('shift_jis', UNICODE_VERSION, quirks: [])
    props = table.props.to_h { [it.constant_name, it.ranges] }
    assert member?(props['ALPHA'], 0x82A0) # あ
    assert member?(props['UPPER'], 0x8260) # Ａ
    assert member?(props['SPACE'], 0x8140) # the ideographic space
    assert member?(props['SCRIPT_HIRAGANA'], 0x8154) # ゝ (row 1)
    refute member?(props['WORD'], 0x8141) # 、
    assert_includes case_maps.maps.map(&:to_h), { op: 'upcase', option: 'none', code: 0x8281, to: [0x8260] }
  end

  # The alignments to Ruby's converters (shift-jis-0x815c-em-dash, shift-jis-0x815f-fullwidth-reverse-solidus) on the original tables.
  def test_converter_alignments
    sjis = CompatRules.charset('shift_jis')
    assert_equal 0x2014, sjis.unicode[0x815C]
    assert_equal 0xFF3C, sjis.unicode[0x815F]
    assert_equal 0x301C, sjis.unicode[0x8160] # the JIS flavor
    assert_equal 0xFF61, sjis.unicode[0xA1]
    assert_equal 0x5C, sjis.unicode[0x5C] # ASCII (as Ruby's encodings), not YEN SIGN
    assert_nil sjis.unicode[0xF040] # a user-defined code: valid, without a mapping
    assert_includes sjis.codes, 0xF040
  end
end
