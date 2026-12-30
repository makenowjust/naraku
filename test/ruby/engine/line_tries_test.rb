# frozen_string_literal: true

require_relative '../test_helper'

# A program that starts with `.*` (that stops at a newline) tries each line head, and the engines have to agree on
# where the needle is, whether it is in a later line, or in none, and from which position the search starts.
module EngineLineTriesTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8
  ENGINES = %i[auto backtrack pike dfa].freeze

  PATTERNS = ['.*zzz', '(.*)zzz', '.*?zzz', '.*zzz$', '.*z.z', '.*previous \(RuntimeError\)', '.*(?:zzz|yyy)', '.*é'].freeze

  STRINGS = [
    '', 'zzz', 'abc', "abc\nzzz", "zzz\nabc", "a\nzzz b\nc", "a\r\nzzz\r\n", "a\n\n\nzzz", "abc\nab\nabc\n",
    "a zz\nz\nzz z", "x\nyyy\nzzz", "a previous (RuntimeError)\nb", "ab\nprevious (RuntimeError", "é\nzzz", "aé\nb",
    "#{"line\n" * 40}zzz", "#{"line\n" * 40}zz"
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

  def test_dot_all
    regexp = new_regexp('.*zzz'.b, UTF_8, dot_allows_newline: true)
    %W[abc\nzzz abc\nab\nabc zzz\nabc\n a\nb\nzzz\n].each do |string|
      bytes = string.b
      regexp.engine = :backtrack
      want = (0..bytes.bytesize).map { regexp.search(bytes, UTF_8, it)&.to_a }
      ENGINES.each do |engine|
        regexp.engine = engine
        assert_equal want, (0..bytes.bytesize).map { regexp.search(bytes, UTF_8, it)&.to_a }, "#{bytes.inspect} (#{engine})"
      end
    end
  end

  # The needle is not in the string, however long it is: each line head is not tried by the engine one by one.
  def test_no_needle_in_a_long_string
    string = ("line of some text\n" * 20_000).b
    ENGINES.each do |engine|
      regexp = new_regexp('.*zzz'.b, UTF_8)
      regexp.engine = engine
      assert_nil regexp.search(string, UTF_8, 0), engine
      assert_nil regexp.search(string, UTF_8, string.bytesize / 2), engine
    end
  end
end

NarakuImplementations.test_classes(EngineLineTriesTest)
