# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require 'kagura'

class KaguraMatchesTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  def ranges(pattern, string)
    Kagura::Regexp.new(pattern.b, UTF_8).matches(string.b, UTF_8).map(&:range)
  end

  def test_empty_matches
    assert_equal [[0, 0], [1, 2], [2, 2], [3, 3]], ranges('b*', 'abc')
    assert_equal [[0, 0], [1, 1], [2, 2], [3, 3]], ranges('a*?', 'aaa')
    assert_equal [[0, 3], [3, 3]], ranges('a*', 'aaa')
    assert_equal [[0, 1], [1, 1], [2, 2]], ranges('a|', 'ab')
  end

  # Not a grapheme cluster.
  def test_advance_by_a_character
    assert_equal [[0, 0], [1, 1], [2, 2]], ranges('', "\r\n")
    assert_equal [[0, 0], [3, 3], [6, 6]], ranges('', "か\u{309A}")
  end

  def test_empty_by_keep
    assert_equal [[1, 1], [2, 2], [3, 3]], ranges('a\K', 'aaa')
    assert_equal ranges('(?<=a)', 'aaa'), ranges('a\K', 'aaa')
  end

  def test_no_match_of_the_same_range
    matches = Kagura::Regexp.new('(a)?\K'.b, UTF_8).matches('aa'.b, UTF_8).map(&:to_a)
    assert_equal [[[1, 1], [0, 1]], [[2, 2], [1, 2]]], matches
    assert_equal [[1, 1], [2, 2], [3, 3]], ranges('a?\K', 'aaa')
    assert_equal [[1, 1], [2, 2]], ranges('a\K|', 'aa')
  end

  # `cat` would be matched from the comma before it, where the empty match
  # was.
  def test_no_other_match_where_an_empty_match_was
    assert_equal [[0, 0], [5, 10], [11, 14]], ranges('(?:\A|,)\K[^,]*+', ',cat,tiger,dog')
    assert_equal [[0, 0], [1, 4], [5, 10], [11, 14]], ranges('(?<=\A|,)[^,]*+', ',cat,tiger,dog')
  end

  def test_begin_of_matching
    assert_equal [[0, 0]], ranges('\G', 'abc')
    assert_equal [[0, 1], [1, 2], [2, 2]], ranges('\Ga?', 'aab')
    assert_equal [[0, 3], [3, 3]], ranges('\Ga*', 'aaa')
    assert_equal [[0, 2], [2, 4], [4, 5], [5, 6], [6, 6]], ranges('\G[^,]*,?', 'a,b,,c')
  end

  def test_from_a_position
    regexp = Kagura::Regexp.new('a'.b, UTF_8)
    assert_equal [[2, 3]], regexp.matches('aba'.b, UTF_8, 1).map(&:range)
  end
end
