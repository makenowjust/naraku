# frozen_string_literal: true

require_relative '../test_helper'

# The lookups of the names of the properties and of the characters, the
# strings of the properties of strings, and the boundaries of the grapheme
# clusters, as `Naraku::Encoding` gives them.
class EncodingLookupTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS

  def test_prop_name_lookup_finds_both_kinds
    assert_equal [:char, Naraku::Encoding.prop_lookup('Lu')], Naraku::Encoding.prop_name_lookup('Lu')
    kind, string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji')
    assert_equal :string, kind
    assert_equal [:string, string_prop], Naraku::Encoding.prop_name_lookup('rgi emoji')
  end

  def test_prop_name_lookup_unknown
    error = assert_raises(Naraku::Error) { Naraku::Encoding.prop_name_lookup('Foo') }
    assert_equal 'invalid character property name', error.message
  end

  def test_char_name_lookup
    assert_equal [:char, [0x61]], UTF_8.char_name_lookup('LATIN SMALL LETTER A')
    assert_equal [:char, [0x61]], UTF_8.char_name_lookup('latin small letter a')
    assert_equal [:sequence, [0x31, 0xFE0F, 0x20E3]], UTF_8.char_name_lookup('KEYCAP DIGIT ONE')
  end

  def test_char_name_lookup_unknown
    error = assert_raises(Naraku::Error) { UTF_8.char_name_lookup('NO SUCH NAME') }
    assert_equal 'invalid character name', error.message
  end

  def test_char_name_lookup_by_charset
    assert_equal [:char, [0x82A0]], SHIFT_JIS.char_name_lookup('HIRAGANA LETTER A', mode: :consistent)
    assert_raises(Naraku::Error) { SHIFT_JIS.char_name_lookup('HIRAGANA LETTER A') }
    assert_raises(Naraku::Error) { SHIFT_JIS.char_name_lookup('LATIN SMALL LETTER SHARP S', mode: :consistent) }
  end

  def test_jis_script_names_flag
    assert SHIFT_JIS.flags.anybits?(Naraku::Encoding::FLAG_COMPAT_JIS_SCRIPT_NAMES)
    assert Naraku::Encoding::EUC_JP.flags.anybits?(Naraku::Encoding::FLAG_COMPAT_JIS_SCRIPT_NAMES)
    refute UTF_8.flags.anybits?(Naraku::Encoding::FLAG_COMPAT_JIS_SCRIPT_NAMES)
  end

  def test_string_prop_strings
    _, string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji')
    strings = UTF_8.string_prop_strings(string_prop)
    assert_includes strings, [0x1F1EF, 0x1F1F5]
    assert(strings.all? { !it.empty? })
    assert_equal strings.uniq.size, strings.size
  end

  # The consistent mode of the carriers' UTF-8 builds its strings (with the
  # codes of the emoji in every combination); the compat mode has those of
  # UTF-8.
  def test_string_prop_strings_built
    _, string_prop = Naraku::Encoding.prop_name_lookup('RGI_Emoji_ZWJ_Sequence')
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
end
