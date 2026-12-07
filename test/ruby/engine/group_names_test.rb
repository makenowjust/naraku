# frozen_string_literal: true

require_relative '../test_helper'

module EngineGroupNamesTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8
  UTF_16LE = Naraku::Encoding::UTF_16LE

  def search(pattern, string, enc = UTF_8)
    new_regexp(pattern.b, enc).search(string.b, enc)
  end

  def test_names
    regexp = new_regexp('(?<b>x)|(?<a>y)(?<b>z)'.b, UTF_8)
    assert_equal({ 'b' => [1, 3], 'a' => [2] }, regexp.names)
    assert_equal %w[b a], regexp.names.keys
    assert_equal 3, regexp.group_number(:b)
    assert_raises(IndexError) { regexp.group_number(:c) }
    assert_empty new_regexp('(x)'.b, UTF_8).names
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

  def test_names_in_utf16
    match = search('(?<a>x)'.encode('UTF-16LE'), 'yx'.encode('UTF-16LE'), UTF_16LE)
    assert_equal [2, 4], match['a'.encode('UTF-16LE')]
  end
end

NarakuImplementations.test_classes(EngineGroupNamesTest)
