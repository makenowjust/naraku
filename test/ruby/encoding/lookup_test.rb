# frozen_string_literal: true

require_relative '../test_helper'

# The lookups of the names of the properties and of the characters, the kinds
# and the strings of the properties of strings, the characters that begin a
# constant name, the grapheme clusters, and whether an encoding has an encoding
# for prism, as `Naraku::Encoding` gives them.
# For the methods that only bind a function of C (the start of a constant name,
# the kinds of the properties of strings, the questions about the grapheme
# clusters), the tests check that the arguments and the results pass through;
# the functions are tested in C (test/cases/constant_start.txt,
# test/cases/unicode_versions.txt, test/c/string_props_invariants.c,
# test/c/grapheme_invariants.c; `rake test:c`).
class EncodingLookupTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS

  def test_prop_name_lookup_finds_both_kinds
    lu = Naraku::Encoding.prop_name_lookup('Lu')
    assert_equal Naraku::Encoding::PropName.new(kind: :char, char_prop: Naraku::Encoding.prop_lookup('Lu'), string_prop: nil), lu
    emoji = Naraku::Encoding.prop_name_lookup('RGI_Emoji')
    assert_pattern { emoji => Naraku::Encoding::PropName[kind: :string, char_prop: nil, string_prop: Integer] }
    assert_equal emoji, Naraku::Encoding.prop_name_lookup('rgi emoji')
  end

  def test_prop_name_lookup_unknown
    error = assert_raises(Naraku::Error) { Naraku::Encoding.prop_name_lookup('Foo') }
    assert_equal 'invalid character property name', error.message
  end

  def char_name(kind, codes) = Naraku::Encoding::CharName.new(kind:, codes:)

  def test_char_name_lookup
    assert_equal char_name(:char, [0x61]), UTF_8.char_name_lookup('LATIN SMALL LETTER A')
    assert_equal char_name(:char, [0x61]), UTF_8.char_name_lookup('latin small letter a')
    assert_equal char_name(:sequence, [0x31, 0xFE0F, 0x20E3]), UTF_8.char_name_lookup('KEYCAP DIGIT ONE')
  end

  def test_char_name_lookup_unknown
    error = assert_raises(Naraku::Error) { UTF_8.char_name_lookup('NO SUCH NAME') }
    assert_equal 'invalid character name', error.message
  end

  def test_char_name_lookup_by_charset
    assert_equal char_name(:char, [0x82A0]), SHIFT_JIS.char_name_lookup('HIRAGANA LETTER A', mode: :consistent)
    assert_raises(Naraku::Error) { SHIFT_JIS.char_name_lookup('HIRAGANA LETTER A') }
    assert_raises(Naraku::Error) { SHIFT_JIS.char_name_lookup('LATIN SMALL LETTER SHARP S', mode: :consistent) }
  end

  def test_jis_script_names_flag
    assert_predicate SHIFT_JIS, :compat_jis_script_names?
    assert_predicate Naraku::Encoding::EUC_JP, :compat_jis_script_names?
    refute_predicate UTF_8, :compat_jis_script_names?
  end

  def test_starts_constant
    assert UTF_8.starts_constant?(0x41)
    refute UTF_8.starts_constant?(0x61)
    # CYRILLIC CAPITAL LETTER TJE was added in Unicode 16.0.
    assert UTF_8.starts_constant?(0x1C89)
    refute UTF_8.starts_constant?(0x1C89, unicode_version: 0x0F0000)
    # Shift_JIS: FULLWIDTH LATIN CAPITAL LETTER A in both modes.
    assert SHIFT_JIS.starts_constant?(0x8260)
    assert SHIFT_JIS.starts_constant?(0x8260, mode: :consistent)
  end

  def test_unicode_upper_or_titlecase
    assert Naraku::Encoding.unicode_upper_or_titlecase?(0x41)
    assert Naraku::Encoding.unicode_upper_or_titlecase?(0x1C5)
    refute Naraku::Encoding.unicode_upper_or_titlecase?(0x61)
    assert Naraku::Encoding.unicode_upper_or_titlecase?(0x1C89, unicode_version: 0x100000)
    refute Naraku::Encoding.unicode_upper_or_titlecase?(0x1C89, unicode_version: Naraku::Encoding::UNICODE_OLDEST_VERSION)
  end

  def test_string_prop_kind
    string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji').string_prop
    assert_equal :static, UTF_8.string_prop_kind(string_prop)
    assert_equal :derived, Naraku::Encoding::UTF8_KDDI.string_prop_kind(string_prop, mode: :consistent)
    assert_equal :unsupported, SHIFT_JIS.string_prop_kind(string_prop)
    assert_equal :static, SHIFT_JIS.string_prop_kind(string_prop, mode: :consistent)
    assert_equal :unsupported, UTF_8.string_prop_kind(Naraku::Encoding.prop_lookup('Lu'))
  end

  def test_string_prop_strings
    string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji').string_prop
    strings = UTF_8.string_prop_strings(string_prop)
    assert_includes strings, [0x1F1EF, 0x1F1F5]
    assert(strings.all? { !it.empty? })
    assert_equal strings.uniq.size, strings.size
  end

  # The consistent mode of the carriers' UTF-8 builds its strings (with the
  # codes of the emoji in every combination); the compat mode has those of
  # UTF-8.
  def test_string_prop_strings_built
    string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji_ZWJ_Sequence').string_prop
    kddi = Naraku::Encoding::UTF8_KDDI
    strings = kddi.string_prop_strings(string_prop, mode: :consistent)
    assert_equal 5206, strings.size
    assert_includes strings, [0xE4FA, 0x200D, 0xE4D1]
    assert_equal strings.sort, strings
    assert_equal UTF_8.string_prop_strings(string_prop), kddi.string_prop_strings(string_prop)
  end

  def test_grapheme_boundaries
    assert_equal [0], UTF_8.grapheme_boundaries(''.b)
    assert_equal [0, 6, 7], UTF_8.grapheme_boundaries("か\u{309A}a".b)
    assert_equal [0, 8, 16], UTF_8.grapheme_boundaries("\u{1F1EF}\u{1F1F5}\u{1F1EF}\u{1F1F5}".b)
    assert_equal [0, 2, 3], UTF_8.grapheme_boundaries("\r\na".b)
  end

  # Shift_JIS ｶﾞ is two clusters in the compat mode (one character each), and
  # one in the consistent mode (the voiced sound mark is Extend in Unicode).
  def test_grapheme_count
    assert_equal 0, UTF_8.grapheme_count(''.b)
    assert_equal 2, UTF_8.grapheme_count("か\u{309A}a".b)
    assert_equal 2, SHIFT_JIS.grapheme_count("\xB6\xDE".b)
    assert_equal 1, SHIFT_JIS.grapheme_count("\xB6\xDE".b, mode: :consistent)
  end

  # The boundaries of "か\u{309A}a" are 0, 6 and 7.
  def test_grapheme_boundary_questions
    text = "か\u{309A}a".b
    assert_equal([true, false, false, true, true], [0, 3, 5, 6, 7].map { UTF_8.grapheme_boundary?(text, it) })
    assert_equal([6, 6, 7, 7, 7], [0, 3, 6, 7, 8].map { UTF_8.grapheme_next_boundary(text, it) })
    assert_equal([0, 0, 0, 6], [0, 3, 6, 7].map { UTF_8.grapheme_prev_boundary(text, it) })
    assert SHIFT_JIS.grapheme_boundary?("\xB6\xDE".b, 1)
    refute SHIFT_JIS.grapheme_boundary?("\xB6\xDE".b, 1, mode: :consistent)
  end

  def test_grapheme_boundary_questions_out_of_text
    text = "か\u{309A}a".b
    assert_raises(ArgumentError) { UTF_8.grapheme_boundary?(text, 8) }
    assert_raises(ArgumentError) { UTF_8.grapheme_boundary?(text, -1) }
    assert_raises(ArgumentError) { UTF_8.grapheme_prev_boundary(text, 8) }
  end

  # UTF-16 and UTF-32 have no encoding for prism.
  def test_has_prism_encoding
    assert UTF_8.has_prism_encoding?
    assert SHIFT_JIS.has_prism_encoding?
    refute Naraku::Encoding::UTF_16LE.has_prism_encoding?
    refute Naraku::Encoding::UTF_32BE.has_prism_encoding?
  end

  # The encodings that have an encoding for prism are those whose
  # `nk_prism_encoding_NAME` include/naraku/prism_encodings.h declares (NAME
  # is the name of the constant in lowercase).
  def test_prism_encodings_are_the_declared_ones
    header = File.read(File.expand_path('../../../include/naraku/prism_encodings.h', __dir__))
    declared = header.scan(/\bnk_prism_encoding_(\w+);/).flatten
    names = Naraku::Encoding.constants.select do |name|
      encoding = Naraku::Encoding.const_get(name)
      encoding.is_a?(Naraku::Encoding) && encoding.has_prism_encoding?
    end
    assert_equal declared.sort, names.map { it.to_s.downcase }.sort
  end
end
