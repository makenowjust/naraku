# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../tools/compat_rules'

# Tests of the charsets (`include/naraku_encoding.h`).
#
# - The compat charsets against their specification: the correct data (the UCD
#   and the original mapping tables) with the quirk rules
#   (`tools/compat_rules.rb`). Every quirk must have an effect, and the
#   charsets in C must be what the rules make. Nothing is compared with Ruby.
# - Expected values written by hand: representative characters and their
#   properties, the classes of case folding, and the names of `\p{...}`.
# - Invariants: the ranges are sorted and agree with `has?`, `fold` and
#   `unfold` are reverse.
class CharsetTest < Minitest::Test
  ASCII_8BIT = Naraku::Encoding::ASCII_8BIT
  US_ASCII = Naraku::Encoding::US_ASCII
  UTF_8 = Naraku::Encoding::UTF_8
  ISO_8859_1 = Naraku::Encoding::ISO_8859_1
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  EUC_JP = Naraku::Encoding::EUC_JP
  WINDOWS_31J = Naraku::Encoding::WINDOWS_31J
  ENCODINGS = [ASCII_8BIT, US_ASCII, UTF_8, ISO_8859_1, SHIFT_JIS, EUC_JP, WINDOWS_31J].freeze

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

  def cprop(name) = Naraku::Encoding.prop_lookup(name)

  def ranges_of(enc, prop) = enc.prop_ranges(cprop(prop)).map { [it.begin, it.end] }

  # The valid codes of an encoding, by the scheme API.
  def valid_codes(enc)
    codes = (0x00..0xFF).to_a
    codes += (0x8100..0xFFFF).to_a if enc == SHIFT_JIS
    codes.select { |code| enc.encode_with_status(code)[0] == :ok }
  end

  # ==========================================================================
  # The compat charsets and their specification
  # ==========================================================================

  UNICODE_VERSION = '17.0.0'

  def member?(ranges, code) = ranges.any? { |a, b| code.between?(a, b) }

  # The CJK compat charsets answer the ctypes of the codes above 0xFF from one
  # interval (and a table of bytes for the others): the same as the ranges of
  # the properties, also for the codes that are not listed characters.
  def test_compat_multibyte_ctypes_by_interval
    COMPAT.each do |name, encodings|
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

  def test_compat_charsets_are_the_rules
    COMPAT.each do |name, encodings|
      table, = CompatRules.build(name, UNICODE_VERSION)
      codes = CompatRules.charset(name).codes
      folds = table.folds.to_h { [[it.code, it.full_only], it.to] }
      encodings.each do |enc|
        table.props.each do |prop|
          message = "#{enc.name}: #{prop.constant_name}"
          assert_equal :static, enc.prop_kind(cprop(prop.name)), message
          assert_equal prop.named, enc.prop_named?(cprop(prop.name)), message
          codes.each do |code|
            assert_equal member?(prop.ranges, code), enc.has?(code, prop.name), "#{message} #{code.to_s(16)}"
          end
        end

        codes.each do |code|
          assert_equal folds.fetch([code, false], [code]), enc.fold(code), "#{enc.name}: fold #{code.to_s(16)}"
          expected_full = folds[[code, true]] || folds.fetch([code, false], [code])
          assert_equal expected_full, enc.fold(code, :full), "#{enc.name}: full fold #{code.to_s(16)}"
        end
      end
    end
  end

  def test_each_fold_class
    simple = UTF_8.fold_classes
    assert_includes simple, [[0x6B], [0x4B, 0x212A]]
    assert_includes simple, [[0x73], [0x53, 0x17F]]
    assert_includes simple, [[0xDF], [0x1E9E]]
    full = UTF_8.fold_classes(:full).select { |folded, _| folded.size > 1 }
    assert_includes full, [[0x73, 0x73], [0xDF, 0x1E9E]]
    assert_includes ISO_8859_1.fold_classes(:full), [[0x73, 0x73], [0xDF]]
    assert_includes UTF_8.fold_classes(:turkish_azeri), [[0x131], [0x49]]

    # Every code that folds to another is in exactly one class, and the classes agree with `fold`.
    ENCODINGS.each do |enc|
      [[], [:full]].each do |options|
        classes = enc.fold_classes(*options)
        members = classes.flat_map(&:last)
        assert_equal members.uniq.size, members.size, "#{enc.name} #{options}"
        classes.each do |folded, codes|
          assert_equal codes.sort, codes
          codes.each { assert_equal folded, enc.fold(it, *options), "#{enc.name}: #{it.to_s(16)}" }
        end
        enc.each_fold(*options) { |code, _| assert_includes members, code, "#{enc.name}: #{code.to_s(16)}" }
      end
    end
  end

  # Every quirk changes the charset from the correct data, so that a quirk
  # without an effect (e.g. after a change of the correct data) is found.
  def test_every_quirk_has_an_effect
    COMPAT.each_key do |name|
      all = CompatRules.quirks_for(name).map(&:id)
      with = CompatRules.build(name, UNICODE_VERSION)
      all.each do |id|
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

  # ==========================================================================
  # Expected values: compat charsets
  # ==========================================================================

  # [encoding, code, property, expected]
  PROPERTY_CASES = [
    # ASCII: no properties beyond ASCII. Ruby's POSIX `Punct` contains symbols such as `$` in non-Unicode encodings.
    [ASCII_8BIT, 0x41, 'Alpha', true], [ASCII_8BIT, 0x80, 'Print', false], [ASCII_8BIT, 0xE9, 'Alpha', false],
    [US_ASCII, 0x24, 'Punct', true], [US_ASCII, 0x24, 'XPosixPunct', true], [US_ASCII, 0x5F, 'Word', true],
    [US_ASCII, 0x0B, 'Space', true], [US_ASCII, 0x7F, 'Cntrl', true],
    # ISO-8859-1: Onigmo's own table, including its definitional differences from Unicode (kept for compatibility).
    [ISO_8859_1, 0xE9, 'Alpha', true], [ISO_8859_1, 0xE9, 'Lower', true], [ISO_8859_1, 0xC9, 'Upper', true],
    [ISO_8859_1, 0xD7, 'Alpha', false], [ISO_8859_1, 0xDF, 'Lower', true], [ISO_8859_1, 0xA0, 'Space', true],
    [ISO_8859_1, 0x85, 'Space', false], [ISO_8859_1, 0x85, 'Cntrl', true],
    [ISO_8859_1, 0xB2, 'Word', true], [ISO_8859_1, 0xA7, 'Punct', false], [ISO_8859_1, 0xAD, 'Punct', true],
    # Shift_JIS: multibyte characters are word, graph and print without any other property;
    # the JIS properties are Onigmo's hand-written tables.
    [SHIFT_JIS, 0x82A0, 'Word', true], [SHIFT_JIS, 0x82A0, 'Graph', true], [SHIFT_JIS, 0x82A0, 'Alpha', false],
    [SHIFT_JIS, 0x8141, 'Word', true], [SHIFT_JIS, 0x8141, 'Punct', false], [SHIFT_JIS, 0x8140, 'Space', false],
    [SHIFT_JIS, 0x8260, 'Upper', false], [SHIFT_JIS, 0x824F, 'Digit', false],
    [SHIFT_JIS, 0x82A0, 'Hiragana', true], [SHIFT_JIS, 0x8340, 'Katakana', true], [SHIFT_JIS, 0x88EA, 'Han', true],
    [SHIFT_JIS, 0x8260, 'Latin', true], [SHIFT_JIS, 0x839F, 'Greek', true], [SHIFT_JIS, 0x8440, 'Cyrillic', true],
    [SHIFT_JIS, 0x8157, 'Han', true], [SHIFT_JIS, 0x82A0, 'Han', false],
    # The half-width katakana in `CR_Katakana` (0xA6..0xAF, 0xB1..0xDD) are Katakana (Onigmo's table has them, but
    # its matching of a property cannot match a single-byte character of Shift_JIS).
    [SHIFT_JIS, 0xA6, 'Katakana', true], [SHIFT_JIS, 0xB1, 'Katakana', true], [SHIFT_JIS, 0xDD, 'Katakana', true],
    [SHIFT_JIS, 0xA1, 'Katakana', false], [SHIFT_JIS, 0xB0, 'Katakana', false], [SHIFT_JIS, 0xDE, 'Katakana', false],
    [SHIFT_JIS, 0xB1, 'Word', true]
  ].freeze

  def test_properties
    PROPERTY_CASES.each do |enc, code, prop, expected|
      assert_equal expected, enc.has?(code, prop), "#{enc.name}: #{code.to_s(16)} #{prop}"
    end
  end

  # [encoding, name, named?] for `\p{...}`. Names are resolved independently of
  # the encoding, so an alias of an accepted property (e.g. `Hira`) is accepted.
  PROP_NAME_CASES = [
    [ASCII_8BIT, 'Alpha', true], [ASCII_8BIT, 'Word', true], [ASCII_8BIT, 'Lu', false], [ASCII_8BIT, 'Latin', false],
    [ASCII_8BIT, 'XPosixPunct', false], [ASCII_8BIT, 'Any', false], [ASCII_8BIT, 'Newline', false],
    [ISO_8859_1, 'Alpha', true], [ISO_8859_1, 'Latin', false], [ISO_8859_1, 'L', false],
    [SHIFT_JIS, 'Hiragana', true], [SHIFT_JIS, 'Hira', true], [SHIFT_JIS, 'Katakana', true], [SHIFT_JIS, 'Han', true],
    [SHIFT_JIS, 'Latin', true], [SHIFT_JIS, 'Greek', true], [SHIFT_JIS, 'Cyrillic', true], [SHIFT_JIS, 'Lu', false],
    [SHIFT_JIS, 'Arabic', false], [SHIFT_JIS, 'XPosixPunct', false],
    [UTF_8, 'Lu', true], [UTF_8, 'Hiragana', true], [UTF_8, 'XPosixPunct', true], [UTF_8, 'Any', true],
    [UTF_8, 'Newline', false]
  ].freeze

  def test_prop_names
    PROP_NAME_CASES.each do |enc, name, named|
      assert_equal named, enc.prop_named?(cprop(name)), "#{enc.name}: \\p{#{name}}"
    end
    # `XPosixPunct` is not named for non-Unicode encodings, but exists for `[[:punct:]]`.
    assert_equal :static, SHIFT_JIS.prop_kind(cprop('XPosixPunct'))
    assert_equal :unsupported, SHIFT_JIS.prop_kind(cprop('Lu'))
  end

  # [encoding, a class of case folding (the folded code first)]
  FOLD_CLASS_CASES = [
    [US_ASCII, [0x61, 0x41]], [ASCII_8BIT, [0xE9]], [ASCII_8BIT, [0xC9]],
    [ISO_8859_1, [0xE9, 0xC9]], [ISO_8859_1, [0xFF]], [ISO_8859_1, [0xD7]], [ISO_8859_1, [0xF7]], [ISO_8859_1, [0xB5]],
    [SHIFT_JIS, [0x8281, 0x8260]], [SHIFT_JIS, [0x83BF, 0x839F]], [SHIFT_JIS, [0x8470, 0x8440]],
    [SHIFT_JIS, [0x82A0]], [SHIFT_JIS, [0xB1]],
    [UTF_8, [0x6B, 0x4B, 0x212A]], [UTF_8, [0x73, 0x53, 0x17F]], [UTF_8, [0x3C9, 0x3A9, 0x2126]],
    [UTF_8, [0x2C]], [UTF_8, [0x77, 0x57]], [UTF_8, [0x3042]]
  ].freeze

  def test_fold_classes
    FOLD_CLASS_CASES.each do |enc, (folded, *others)|
      ([folded] + others).each do |code|
        assert_equal [folded], enc.fold(code), "#{enc.name}: fold #{code.to_s(16)}"
      end
      unfolded = enc.unfold([folded]).select { |len, _| len == 1 }.map(&:last)
      assert_equal others.sort, unfolded.sort, "#{enc.name}: unfold #{folded.to_s(16)}"
    end
  end

  def test_full_fold
    assert_equal [0xDF], ISO_8859_1.fold(0xDF)
    assert_equal [0x73, 0x73], ISO_8859_1.fold(0xDF, :full)
    # `S` folds to a prefix (`s`) of `ss`.
    assert_equal [[1, 0x53], [2, 0xDF]], ISO_8859_1.unfold([0x73, 0x73], :full)

    assert_equal [0xDF], UTF_8.fold(0xDF)
    assert_equal [0x73, 0x73], UTF_8.fold(0xDF, :full)
    assert_includes UTF_8.unfold([0x73, 0x73], :full), [2, 0xDF]
    assert_includes UTF_8.unfold([0x73, 0x73], :full), [2, 0x1E9E]
  end

  def test_turkish_and_ascii_only_fold
    assert_equal [0x131], UTF_8.fold(0x49, :turkish_azeri)
    assert_equal [0x69], UTF_8.fold(0x130, :turkish_azeri)
    assert_equal [0x69], UTF_8.fold(0x49)

    ENCODINGS.each do |enc|
      assert_equal [0x61], enc.fold(0x41, :ascii_only), enc.name
      assert_equal [[1, 0x41]], enc.unfold([0x61], :ascii_only), enc.name
    end
    assert_equal [0x212A], UTF_8.fold(0x212A, :ascii_only)
    assert_equal [0xC9], ISO_8859_1.fold(0xC9, :ascii_only)
    # NK_FOLD_ASCII_ONLY is with NK_FOLD_FULL the same as alone.
    assert_equal [0x17F], UTF_8.fold(0x17F, :ascii_only, :full)
  end

  # nk_encoding_unfold_exact gives the items of nk_encoding_unfold with the full length.
  def test_unfold_exact
    ENCODINGS.each do |enc|
      enc.each_fold(:full) do |_, folded|
        %i[full].each do |flag|
          all = enc.unfold(folded, flag)
          assert_equal all.select { |len, _| len == folded.size }, enc.unfold(folded, flag, exact: true), enc.name
        end
      end
    end
    assert_equal [[2, 0xDF], [2, 0x1E9E]], UTF_8.unfold([0x73, 0x73], :full, exact: true)
  end

  # A bit other than those of nk_fold_flag_t, and the two tailorings together,
  # are invalid (the tailorings exclude each other).
  def test_invalid_fold_flags
    [1 << 5, Naraku::FOLD_ASCII_ONLY | Naraku::FOLD_TURKISH_AZERI, Naraku::FOLD_ASCII_ONLY | Naraku::FOLD_LITHUANIAN,
     Naraku::FOLD_TURKISH_AZERI | Naraku::FOLD_LITHUANIAN].each do |invalid|
      ENCODINGS.each do |enc|
        assert_equal [], enc.fold(0x41, invalid), enc.name
        assert_equal [], enc.unfold([0x61], invalid), enc.name
        assert_equal [], enc.unfold([0x61], invalid, exact: true), enc.name
        error = assert_raises(Naraku::Error) { enc.each_fold(invalid) { nil } }
        assert_equal 'invalid case folding flags', error.message
        assert_raises(Naraku::Error) { enc.fold_classes(invalid) }
      end
    end
  end

  # ==========================================================================
  # Expected values: the Unicode charset
  # ==========================================================================

  def test_unicode_properties
    assert UTF_8.has?(0x3042, 'Hiragana')
    assert UTF_8.has?(0x41, 'Lu')
    refute UTF_8.has?(0x61, 'Lu')
    assert UTF_8.has?(0x1F600, 'Emoji')
    assert UTF_8.has?(0x10FFFF, 'Cn')
    assert UTF_8.has?(0xE000, 'Co')
    # `Punct` is the General_Category P; `XPosixPunct` (`[[:punct:]]`) adds ASCII symbols.
    refute UTF_8.has?(0x24, 'Punct')
    assert UTF_8.has?(0x24, 'XPosixPunct')
    assert UTF_8.has?(0x3001, 'Punct')
    # `Newline` is internal.
    assert UTF_8.has?(0x0A, 'Newline')
    refute UTF_8.prop_named?(cprop('Newline'))
  end

  def test_consistent_charset
    ENCODINGS.each { assert it.charset?(:consistent), it.name }
  end

  # ==========================================================================
  # Expected values: the consistent charsets of non-Unicode encodings (under
  # the `v` flag; the properties are derived from the table from codes to Unicode)
  # ==========================================================================

  def codes_of(enc, name, mode) = enc.prop_ranges(cprop(name), mode:).flat_map(&:to_a)

  def test_consistent_properties_are_derived
    assert_equal :derived, SHIFT_JIS.prop_kind(cprop('Lu'), mode: :consistent)
    assert SHIFT_JIS.prop_named?(cprop('Lu'), mode: :consistent)
    refute SHIFT_JIS.prop_named?(cprop('Lu'))
  end

  def test_consistent_shift_jis
    # CJK characters are not all word, graph and print: [[:alpha:]] matches
    # 6,758 more characters than in the compat charset, and the ideographic
    # space is a space.
    compat = codes_of(SHIFT_JIS, 'Alpha', :compat)
    consistent = codes_of(SHIFT_JIS, 'Alpha', :consistent)
    assert_equal 6758, (consistent - compat).size
    assert_empty compat - consistent
    assert SHIFT_JIS.has?(0x8140, 'Space', mode: :consistent)
    refute SHIFT_JIS.has?(0x8140, 'Space')
    refute SHIFT_JIS.has?(0x8141, 'Word', mode: :consistent) # 、
    assert SHIFT_JIS.has?(0x8141, 'Word')
    # \p{Hiragana} is the Unicode set: ゝ (0x8154) is in it.
    assert SHIFT_JIS.has?(0x8154, 'Hiragana', mode: :consistent)
    assert_equal 85, codes_of(SHIFT_JIS, 'Hiragana', :consistent).size
    # Uppercase and lowercase: Latin, Greek and Cyrillic, ASCII and full-width.
    assert_equal 110, codes_of(SHIFT_JIS, 'Lu', :consistent).size
    # The codes without a mapping: the user-defined area is Co, the others are
    # Cn.
    assert_equal 1880, codes_of(SHIFT_JIS, 'Co', :consistent).size
    assert SHIFT_JIS.has?(0xF040, 'Co', mode: :consistent)
    assert SHIFT_JIS.has?(0xF040, 'Assigned', mode: :consistent)
    assert SHIFT_JIS.has?(0x85A0, 'Cn', mode: :consistent)
    refute SHIFT_JIS.has?(0x85A0, 'Assigned', mode: :consistent)
    refute SHIFT_JIS.has?(0x85A0, 'Graph', mode: :consistent)
    assert_equal 1880 + 2521, (codes_of(SHIFT_JIS, 'Co', :consistent) + codes_of(SHIFT_JIS, 'Cn', :consistent)).size
    # Only the valid codes: Any is the valid codes of Shift_JIS.
    assert_equal 128 + 63 + ((31 + 29) * 188), codes_of(SHIFT_JIS, 'Any', :consistent).size
    refute SHIFT_JIS.has?(0x8100, 'Any', mode: :consistent)
    # The case folding: the full-width letters fold (as in the compat charset).
    assert_equal [0x8281], SHIFT_JIS.fold(0x8260, mode: :consistent)
  end

  def test_consistent_latin1
    # The superscript digits are not word (a quirk of the compat charset).
    refute ISO_8859_1.has?(0xB2, 'Word', mode: :consistent)
    assert ISO_8859_1.has?(0xB2, 'Word')
    # The class of µ is µ alone: μ (U+03BC) is not in ISO-8859-1 (the case
    # folding is restricted to the charset).
    assert_equal [0xB5], ISO_8859_1.fold(0xB5, mode: :consistent)
    assert_equal [], ISO_8859_1.unfold([0xB5], mode: :consistent)
    # A multi-code folding whose codes are all in the charset.
    assert_equal [0x73, 0x73], ISO_8859_1.fold(0xDF, :full, mode: :consistent)
    assert_equal 256, codes_of(ISO_8859_1, 'Any', :consistent).size
  end

  # ==========================================================================
  # Property names
  # ==========================================================================

  def test_prop_lookup
    newline = cprop('NEWLINE')
    (%w[newline NewLine nEWlINE NEW_LINE NEW-LINE] + ['NEW LINE', '  N-E-W__L-I-N-E  ']).each do |name|
      assert_equal newline, cprop(name), name
    end
    %w[NEWLINE Alpha Blank Cntrl Digit Graph Lower Print XPosixPunct Space Upper XDigit Word Alnum ASCII Punct]
      .each_with_index { |name, id| assert_equal id, cprop(name), name }

    katakana = cprop('Katakana')
    %w[Kana Script=Katakana sc=Kana Script=Kana].each { assert_equal katakana, cprop(it), it }
    refute_equal katakana, cprop('scx=Katakana')
    assert_raises(Naraku::Error) { cprop('InvalidProperty') }
    assert_raises(Naraku::Error) { cprop('Alphá') }
  end

  # ==========================================================================
  # Invariants
  # ==========================================================================

  PROPS = %w[Alpha Blank Cntrl Digit Graph Lower Print Punct XPosixPunct Space Upper XDigit Word Alnum ASCII
             Hiragana Katakana Han Latin Greek Cyrillic Lu L Nd].freeze

  def test_ranges_agree_with_has
    ENCODINGS.each do |enc|
      codes = enc == UTF_8 ? (0x0..0x10FFFF).step(97).to_a + (0x0..0x3100).to_a : valid_codes(enc)
      PROPS.each do |prop|
        next unless enc.prop_kind(cprop(prop)) == :static

        ranges = enc.prop_ranges(cprop(prop))
        ranges.each_cons(2) { |a, b| assert_operator a.end + 1, :<, b.begin, "#{enc.name}: #{prop}" }
        codes.each do |code|
          assert_equal ranges.any? { it.cover?(code) }, enc.has?(code, prop), "#{enc.name}: #{prop} #{code.to_s(16)}"
        end
      end
    end
  end

  def test_fold_and_unfold_are_reverse
    ENCODINGS.each do |enc|
      [[], [:full]].each do |options|
        enc.each_fold(*options) do |code, folded|
          assert_equal folded, enc.fold(code, *options), "#{enc.name}: #{code.to_s(16)} #{options}"
          assert_includes enc.unfold(folded, *options).map(&:last), code, "#{enc.name}: #{code.to_s(16)} #{options}"
          # The folded codes fold to themselves (the classes are closed).
          folded.each { assert_equal [it], enc.fold(it, *options), "#{enc.name}: #{it.to_s(16)} #{options}" }
        end
      end
    end
  end
end
