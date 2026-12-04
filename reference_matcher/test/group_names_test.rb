# frozen_string_literal: true

require_relative '../../test/test_helper'
require 'reference_matcher'

# A match looked up by the names of the groups (as `MatchData#[]` with a
# name): of the groups of a name, the one of the largest number that is set.
class ReferenceGroupNamesTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  UTF_16LE = Naraku::Encoding::UTF_16LE

  def search(pattern, string, enc = UTF_8)
    ReferenceMatcher::Regexp.new(pattern.b, enc).search(string.b, enc)
  end

  def test_names
    regexp = ReferenceMatcher::Regexp.new('(?<a>x)|(?<b>y)(?<a>z)'.b, UTF_8)
    assert_equal({ 'a' => [1, 3], 'b' => [2] }, regexp.names)
  end

  def test_group_by_name
    match = search('(?<year>\d+)-(?<month>\d+)', 'on 2026-12')
    assert_equal [3, 7], match[:year]
    assert_equal [8, 10], match['month']
    assert_equal 8, match.begin(:month)
    assert_equal 10, match.end(:month)
    assert_equal [3, 10], match[0]
    assert_equal [3, 7], match[1]
  end

  def test_duplicate_names
    assert_equal [1, 2], search('(?<a>x)|(?<b>y)(?<a>z)', 'yz')[:a]
    assert_equal [0, 1], search('(?<a>x)|(?<a>y)', 'x')[:a]
    assert_equal [1, 2], search('(?<a>.)(?<a>.)', 'xy')[:a]
    assert_nil search('(?<a>x)?(?<a>y)?', '')[:a]
  end

  def test_unknown_name
    match = search('(?<a>x)', 'x')
    assert_raises(IndexError) { match[:b] }
  end

  # The names are the bytes of the names in the encoding of the pattern.
  def test_names_in_utf16
    match = search('(?<a>x)'.encode('UTF-16LE'), 'yx'.encode('UTF-16LE'), UTF_16LE)
    assert_equal [2, 4], match['a'.encode('UTF-16LE')]
  end
end
