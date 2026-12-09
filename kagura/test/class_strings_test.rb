# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require 'kagura'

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

  def test_char_of_folded_string
    assert_search [[0, 2]], '(*string_escapes)[\q{ss|}]', 'ß', ignore_case: true
    assert_search [[0, 2]], '(*string_escapes)(*class_sets)[\q{ss|}]', 'ß', ignore_case: true
    assert_search [[0, 0]], '(*string_escapes)[\q{ss|}]', 'SS', ignore_case: true
    assert_search nil, '(*string_escapes)(*case_fold=simple)[\q{ss}]', 'ß', ignore_case: true
  end

  def test_strings_in_lookbehind
    assert_search [[2, 3]], '(*string_escapes)(?<=[\q{ab}])c', 'abc'
    assert_search [[2, 3]], '(*string_escapes)(*class_sets)(?<=\A[a\q{ab}])c', 'abc'
  end

  def test_complement_ignores_strings
    assert_search [[0, 1]], '(*string_escapes)[a[^\u{61 62}]]', 'c'
    assert_search nil, '(*string_escapes)[^\q{ab}[^\q{cd}]]', 'c'
  end

  def test_complement_of_strings_span
    assert_compile_error 'negated character class may contain strings (at span 32...44)', '(*string_escapes)(*class_sets)[a[^\u{61 62}]]'
  end

  def test_recursion_through_empty_string
    assert_compile_error 'recursion may come back to the same position (at span 24...29)', '(*string_escapes)([\q{}]\g<1>|b)'
    assert_search [[0, 3], [0, 3]], '(*string_escapes)([a\q{}&&a]\g<1>|b)', 'aab'
    assert_search [[0, 3], [0, 3]], '(*string_escapes)(*class_sets)([\q{|a}--\q{}]\g<1>|b)', 'aab'
  end
end
