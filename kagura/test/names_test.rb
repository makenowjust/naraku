# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require 'kagura'

# The names written in a pattern (`\p{...}`, `\N{...}`), resolved when the
# reference implementation compiles the pattern. The patterns are compiled
# under `(*character_names)` unless a test says otherwise.
class KaguraNamesTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  UTF_16LE = Naraku::Encoding::UTF_16LE
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  ASCII_8BIT = Naraku::Encoding::ASCII_8BIT

  def compile(pattern, enc = UTF_8, character_names: true, **)
    Kagura::Regexp.new(pattern.b, enc, character_names:, **)
  end

  def assert_compile_error(message, pattern, enc = UTF_8, **)
    error = assert_raises(Naraku::ParseError) { compile(pattern, enc, **) }
    assert_equal message, error.message.lines.first.chomp
  end

  def assert_search(expected, pattern, string, enc = UTF_8, **)
    match = compile(pattern, enc, **).search(string.b, enc)
    if expected.nil?
      assert_nil match
    else
      assert_equal expected, match&.to_a
    end
  end

  # ----------------------------------------------------------------------
  # Properties
  # ----------------------------------------------------------------------

  def test_props
    assert_search [[1, 3]], '\p{Lu}+', 'aBCd'
    assert_search [[2, 4]], '\P{Lu}+', 'ABcdE'
    assert_search [[2, 4]], '[\p{^Lu}]+', 'ABcdE'
    assert_search [[1, 9]], '(*string_escapes)(*class_sets)\p{RGI_Emoji}', "a\u{1F1EF}\u{1F1F5}"
  end

  def test_unknown_prop
    assert_compile_error 'invalid character property name (at span 3...6)', '\p{Foo}'
    assert_compile_error 'invalid character property name (at span 4...7)', '[\p{Foo}]'
    assert_compile_error 'invalid character property name (at span 3...7)', '\p{Ｌu}'
    assert_compile_error 'invalid character property name (at span 4...7)', '\p{^Foo}'
    assert_compile_error 'invalid character property name (at span 3...12)', '\p{No\x53uch}'
    assert_compile_error 'invalid character property name (at span 4...13)', '[\p{No\x53uch}]'
  end

  # A property of strings needs `(*string_escapes)` first, then
  # `(*class_sets)`.
  def test_string_prop_needs_switches
    assert_compile_error 'strings without (*string_escapes) (at span 3...12)', '\p{RGI_Emoji}'
    assert_compile_error 'strings without (*string_escapes) (at span 16...25)', '(*class_sets)\p{RGI_Emoji}'
    assert_compile_error 'strings without (*class_sets) (at span 20...29)', '(*string_escapes)\p{RGI_Emoji}'
    assert_compile_error 'strings without (*class_sets) (at span 21...30)', '(*string_escapes)[\p{RGI_Emoji}]'
  end

  def test_complement_of_string_prop
    assert_compile_error 'negated character class may contain strings (at span 30...43)', '(*string_escapes)(*class_sets)\P{RGI_Emoji}'
    assert_compile_error 'negated character class may contain strings (at span 31...45)', '(*string_escapes)(*class_sets)[\p{^RGI_Emoji}]'
  end

  # The compat charsets of the encodings that are not of Unicode name the
  # POSIX properties, and the Japanese ones also six scripts.
  def test_props_by_charset
    assert_search [[0, 2]], '\p{Hiragana}', "\x82\xA0", SHIFT_JIS
    assert_search [[0, 1]], '\p{Alpha}', 'a', SHIFT_JIS
    assert_compile_error 'unsupported character property (at span 3...9)', '\p{Arabic}', SHIFT_JIS
    assert_compile_error 'unsupported character property (at span 3...11)', '\p{Hiragana}', ASCII_8BIT
    assert_compile_error 'unsupported character property (at span 3...14)', '\p{XPosixPunct}', ASCII_8BIT
    assert_compile_error 'unsupported character property (at span 3...10)', '\p{Newline}'
    assert_search nil, '(*unicode_consistent)\p{Arabic}', "\x82\xA0", SHIFT_JIS
  end

  def test_string_prop_by_charset
    assert_compile_error 'unsupported character property (at span 33...42)', '(*string_escapes)(*class_sets)\p{RGI_Emoji}', SHIFT_JIS
  end

  # ----------------------------------------------------------------------
  # Names of characters
  # ----------------------------------------------------------------------

  # Without `(*character_names)`, `\N` is an unknown escape, and `{...}` is
  # the characters after it.
  def test_char_name_without_character_names
    assert_search [[0, 23]], '\N{LATIN SMALL LETTER A}', 'N{LATIN SMALL LETTER A}', character_names: false
    assert_search nil, '\N{LATIN SMALL LETTER A}', 'a', character_names: false
    assert_search [[0, 1]], '(*character_names)\N{LATIN SMALL LETTER A}', 'a', character_names: false
  end

  # A character of `\N{...}` joins the literals next to it: `s` and `s` are
  # one run, which reads `ß` under `i`.
  def test_char_name_joins_literals
    assert_search [[1, 4]], 'a\N{LATIN SMALL LETTER B}c', 'xabc'
    assert_search [[0, 2]], '\N{LATIN SMALL LETTER S}s', 'ß', is_ignore_case: true
    assert_search [[0, 2]], '\N{LATIN SMALL LETTER S}\N{LATIN SMALL LETTER S}', 'ß', is_ignore_case: true
    assert_search nil, '(?i:s)\N{LATIN SMALL LETTER S}', 'ß'
  end

  # A named character sequence needs `(*string_escapes)` (not
  # `(*class_sets)`).
  def test_named_sequence
    assert_search [[1, 8]], '(*string_escapes)\N{KEYCAP DIGIT ONE}', "x1\u{FE0F}\u{20E3}"
    assert_search [[1, 8]], '(*string_escapes)[\N{KEYCAP DIGIT ONE}]', "x1\u{FE0F}\u{20E3}"
    assert_compile_error 'strings without (*string_escapes) (at span 3...19)', '\N{KEYCAP DIGIT ONE}'
    assert_compile_error 'strings without (*string_escapes) (at span 4...20)', '[\N{KEYCAP DIGIT ONE}]'
    assert_compile_error 'strings without (*string_escapes) (at span 16...32)', '(*class_sets)\N{KEYCAP DIGIT ONE}'
  end

  # Out of a class, a named character sequence is one string: a quantifier
  # repeats all of it, and without one it joins the literals next to it (one
  # run under `i`).
  def test_named_sequence_out_of_class
    assert_search [[0, 14]], '(*string_escapes)\A\N{KEYCAP DIGIT ONE}+\z', "1\u{FE0F}\u{20E3}" * 2
    assert_search nil, '(*string_escapes)\A\N{KEYCAP DIGIT ONE}+\z', "1\u{FE0F}\u{20E3}\u{20E3}"
    assert_search [[0, 9]], '(*string_escapes)a\N{KEYCAP DIGIT ONE}b', "a1\u{FE0F}\u{20E3}b"
  end

  # In a class, a named character sequence is a string, also in `\q{...}`,
  # where it adds all of its characters.
  def test_named_sequence_in_string_disjunction
    assert_search [[0, 8]], '(*string_escapes)[\q{\N{KEYCAP DIGIT ONE}!|a}]', "1\u{FE0F}\u{20E3}!"
    assert_search [[0, 7]], '(*string_escapes)\A[\q{\N{KEYCAP DIGIT ONE}}]\z', "1\u{FE0F}\u{20E3}"
  end

  # The span of a name alone in `\q{...}` is that of the name.
  def test_name_in_string_disjunction_span
    assert_compile_error 'invalid character name (at span 24...31)', '(*string_escapes)[\q{\N{NO SUCH}}]'
    assert_compile_error 'invalid character name (at span 24...31)', '(*string_escapes)[\q{\N{NO SUCH}a}]'
  end

  # A name with an escape spans the name as written.
  def test_escaped_name_span
    assert_compile_error 'invalid character name (at span 3...13)', '\N{NO\x20SUCH}'
    assert_compile_error 'invalid character name (at span 24...34)', '(*string_escapes)[\q{\N{NO\x20SUCH}}]'
    assert_compile_error 'invalid character name (at span 4...14)', '[\N{NO\x20SUCH}-z]'
    assert_compile_error 'invalid character name (at span 6...16)', '[a-\N{NO\x20SUCH}]'
  end

  def test_unknown_char_name
    assert_compile_error 'invalid character name (at span 3...15)', '\N{NO SUCH NAME}'
  end

  def test_char_names_by_charset
    assert_compile_error 'unsupported character name (at span 3...20)', '\N{HIRAGANA LETTER A}', SHIFT_JIS
    assert_search [[0, 2]], '(*unicode_consistent)\N{HIRAGANA LETTER A}', "\x82\xA0", SHIFT_JIS
    assert_compile_error 'character name not in the encoding (at span 24...50)',
                         '(*unicode_consistent)\N{LATIN SMALL LETTER SHARP S}', SHIFT_JIS
  end

  def test_ranges_of_char_names
    assert_search [[1, 4]], '[\N{LATIN SMALL LETTER A}-\N{LATIN SMALL LETTER C}]+', 'xabcd'
    assert_compile_error 'character class range out of order (at span 1...27)', '[\N{LATIN SMALL LETTER C}-a]'
    assert_compile_error 'invalid character class range (at span 21...37)', '(*string_escapes)[\N{KEYCAP DIGIT ONE}-z]'
    assert_compile_error 'invalid character class range (at span 23...39)', '(*string_escapes)[a-\N{KEYCAP DIGIT ONE}]'
    assert_compile_error 'strings without (*string_escapes) (at span 6...22)', '[a-\N{KEYCAP DIGIT ONE}]'
  end

  # The spans of the names are in the bytes of the encoding.
  def test_spans_in_utf16
    assert_compile_error 'invalid character property name (at span 6...12)', '\p{Foo}'.encode('UTF-16LE'), UTF_16LE
    assert_compile_error 'invalid character name (at span 58...72)',
                         '[\N{LATIN SMALL LETTER A}-\N{NO SUCH}]'.encode('UTF-16LE'), UTF_16LE
  end
end
