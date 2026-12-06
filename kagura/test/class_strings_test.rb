# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require 'kagura'

# The strings of the character classes under `(*string_escapes)`
# (`\u{61 62}`, `\q{ab|}`), beyond the test cases of the specification.
class KaguraClassStringsTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  def assert_search(expected, pattern, string, **)
    match = Kagura::Regexp.new(pattern.b, UTF_8, **).search(string.b, UTF_8)
    if expected.nil?
      assert_nil match
    else
      assert_equal expected, match&.to_a
    end
  end

  def assert_compile_error(message, pattern, **)
    error = assert_raises(Naraku::ParseError) { Kagura::Regexp.new(pattern.b, UTF_8, **) }
    assert_equal message, error.message.lines.first.chomp
  end

  # Under `i`, a character whose case folding is that of a string of the set
  # (`ß` of `ss`) is a character of the set: it is tried before the empty
  # string, which is tried right after one character by default, and last
  # under `(*class_sets)`.
  def test_char_of_folded_string
    assert_search [[0, 2]], '(*string_escapes)[\q{ss|}]', 'ß', is_ignore_case: true
    assert_search [[0, 2]], '(*string_escapes)(*class_sets)[\q{ss|}]', 'ß', is_ignore_case: true
    assert_search [[0, 0]], '(*string_escapes)[\q{ss|}]', 'SS', is_ignore_case: true
    assert_search nil, '(*string_escapes)(*case_fold=simple)[\q{ss}]', 'ß', is_ignore_case: true
  end

  # The strings are read backward in a lookbehind.
  def test_strings_in_lookbehind
    assert_search [[2, 3]], '(*string_escapes)(?<=[\q{ab}])c', 'abc'
    assert_search [[2, 3]], '(*string_escapes)(*class_sets)(?<=\A[a\q{ab}])c', 'abc'
  end

  # The complement is an error at its span, the outer one first.
  def test_complement_of_strings_span
    assert_compile_error 'negated character class may contain strings (at span 19...31)', '(*string_escapes)[a[^\u{61 62}]]'
    assert_compile_error 'negated character class may contain strings (at span 17...35)', '(*string_escapes)[^\q{ab}[^\q{cd}]]'
  end

  # A class whose set has the empty string may read nothing: a call through it
  # may come back to the same position.
  def test_recursion_through_empty_string
    assert_compile_error 'recursion may come back to the same position (at span 24...29)', '(*string_escapes)([\q{}]\g<1>|b)'
    assert_search [[0, 3], [0, 3]], '(*string_escapes)([a\q{}&&a]\g<1>|b)', 'aab'
    assert_search [[0, 3], [0, 3]], '(*string_escapes)(*class_sets)([\q{|a}--\q{}]\g<1>|b)', 'aab'
  end
end
