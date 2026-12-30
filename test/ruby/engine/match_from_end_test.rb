# frozen_string_literal: true

require_relative '../test_helper'

# A pattern that ends at the end of the string is read back from it by the DFA, after one search for its needle, and the
# engines have to agree on whether the needle is in the string, where it is, and from which position the search starts.
module EngineMatchFromEndTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8
  ENGINES = %i[auto backtrack pike dfa].freeze

  PATTERNS = [
    'X([^X]*)\z', 'foo\z', 'foo$', '(?:ab|cd)e\z', '[xyz]q\z', 'é\z', '\bfoo\z', 'foo\n?\z', '(?i)foo\z', 'a.c\z',
    '(?<=a)b\z', 'a(?=b)b\z', 'o+\z'
  ].freeze

  STRINGS = [
    '', 'X', 'foo', 'abc', 'Xabc', 'abcX', 'aXb', 'XX', 'XabcX', "foo\n", "foo\nbar", "bar\nfoo", 'a foo', 'afoo',
    'abe', 'cde', 'xq', 'aq', 'é', 'aé', 'ab', 'abb', 'FOO', 'aXc', "#{'ab' * 40}foo", "#{'ab' * 40}fo", 'foooo'
  ].freeze

  def compare(pattern, string)
    bytes = string.b
    regexp = new_regexp(pattern.b, UTF_8)
    regexp.engine = :backtrack
    (0..bytes.bytesize).each do |start|
      want = regexp.search(bytes, UTF_8, start)&.to_a
      ENGINES.each do |engine|
        regexp.engine = engine
        assert_equal [want], [regexp.search(bytes, UTF_8, start)&.to_a],
                     "/#{pattern}/ in #{bytes.inspect[0, 80]} at #{start} (#{engine})"
      end
      regexp.engine = :backtrack
    end
  end

  def test_searches
    STRINGS.each { |string| PATTERNS.each { compare(it, string) } }
  end

  # The needle is not in the string, however long it is: the DFA does not read all of it back.
  def test_no_needle_in_a_long_string
    string = ('some text of a line, ' * 10_000).b
    ENGINES.each do |engine|
      regexp = new_regexp('X([^X]*)\z'.b, UTF_8)
      regexp.engine = engine
      assert_nil regexp.search(string, UTF_8, 0), engine
      assert_nil regexp.search(string, UTF_8, string.bytesize / 2), engine
    end
  end
end

NarakuImplementations.test_classes(EngineMatchFromEndTest)
