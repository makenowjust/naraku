# frozen_string_literal: true

require_relative '../test_helper'

module EngineSearchBackwardTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  ENGINES = %i[auto backtrack pike dfa].freeze

  def search(pattern, string, start, enc = UTF_8)
    new_regexp(pattern.encode(enc.name).b, enc).search(string.encode(enc.name).b, enc, start, direction: :backward)&.to_a
  end

  def assert_backward(expected, pattern, string, start, enc = UTF_8)
    regexp = new_regexp(pattern.b, enc)
    ENGINES.each do |engine|
      regexp.engine = engine
      actual = regexp.search(string.b, enc, start, direction: :backward)&.to_a&.first
      assert_equal [expected], [actual], "/#{pattern}/ in #{string.b.inspect[0, 80]} back from #{start} (#{engine})"
    end
  end

  def prefilter_kind(pattern, enc = UTF_8)
    lower_tree(pattern.b, Naraku.parse(pattern.b, enc), enc)[-2][0]
  end

  def test_positions
    assert_equal [[3, 4]], search('a', 'abca', 4)
    assert_equal [[0, 1]], search('a', 'abca', 2)
    assert_equal [[3, 4]], search('a', 'abca', 10)
    assert_nil search('d', 'abca', 4)
  end

  def test_end_of_previous_match
    assert_equal [[1, 2]], search('\Ga', 'aab', 1)
    assert_nil search('\Ga', 'aab', 2)
    assert_equal [[1, 2]], search('a\G', 'aab', 2)
  end

  def test_characters
    assert_equal [[0, 3]], search('あ', 'あいあ', 5)
    assert_nil search('\\\\', 'ソx', 3, SHIFT_JIS)
    assert_equal [[0, 2]], search('ソ', 'ソソ', 1, SHIFT_JIS)
  end

  def test_unknown_direction
    assert_raises(ArgumentError) { new_regexp('a'.b, UTF_8).search('a', UTF_8, 0, direction: :up) }
  end

  def test_needles
    assert_equal Naraku::Compiler::Runtime::PREFILTER_LITERAL, prefilter_kind('xyz')
    assert_equal Naraku::Compiler::Runtime::PREFILTER_LITERALS, prefilter_kind('foo|bar|baz')
    assert_equal Naraku::Compiler::Runtime::PREFILTER_SETS, prefilter_kind('[ab][cd][ef]')
    far = "#{'-' * 3000}xyz#{'-' * 5000}xyz#{'-' * 4000}"
    assert_backward [3000, 3003], 'xyz', far, 8002
    assert_backward [8003, 8006], 'xyz', far, far.bytesize
    assert_backward nil, 'xyz', far, 2999
    assert_backward [2997, 3001], '\w{1,5}xyz', "#{'-' * 2995}abcxyz-", 2998
    assert_backward [2995, 3001], '(\w)\w\wxyz', "#{'-' * 2995}abcxyz-", 2998
    assert_backward [1, 4], 'a.c', 'xabc-abd-ac', 10
    literals = "#{'-' * 1000}bar#{'-' * 1000}baz#{'-' * 1000}"
    assert_backward [2003, 2006], 'foo|bar|baz', literals, literals.bytesize
    assert_backward [1000, 1003], 'foo|bar|baz', literals, 2002
    assert_backward nil, 'foo|bar|baz', literals, 999
    wide = "#{'漢字' * 500}xyzé😀#{'ä' * 1000}xyz#{'-' * 10}"
    assert_backward [5007, 5012], '\p{Word}{1,5}xyz', wide, wide.bytesize
    assert_backward [2997, 3003], '\p{Word}{1,5}xyz', wide, 4000
    assert_backward [2997, 3003], '[^-]{1,6}xyz', wide, 3004
    sets = "#{'-' * 100}ace#{'-' * 100}bdf#{'-' * 100}"
    assert_backward [203, 206], '[ab][cd][ef]', sets, sets.bytesize
    assert_backward [100, 103], '[ab][cd][ef]', sets, 202
  end

  def test_needles_at_boundaries
    sjis = "\\x\x83\\x\x83\\x".b
    assert_backward [0, 2], '\\\\x', sjis, sjis.bytesize, SHIFT_JIS
    assert_backward [5, 8], "\x83\\x".b, sjis, sjis.bytesize, SHIFT_JIS
    long = "#{"\x83\\".b * 3000}x".b
    assert_backward nil, '\\\\x', long, long.bytesize, SHIFT_JIS
    assert_backward [5998, 6001], "\x83\\x".b, long, long.bytesize, SHIFT_JIS
  end

  def test_broken_bytes
    broken = "a\xE3\x81xyz\xFFxyz\x80".b
    assert_backward [7, 10], 'xyz', broken, broken.bytesize
    assert_backward [3, 6], 'xyz', broken, 6
    assert_backward [0, 1], 'a', broken, broken.bytesize
    assert_backward [6, 10], '.xyz', broken, broken.bytesize
  end

  def test_anchors
    assert_backward [2, 4], 'ab$', "abab\nab", 3
    assert_backward [5, 7], 'ab$', "abab\nab", 7
    assert_backward [5, 7], 'ab\z', "abab\nab", 7
    assert_backward nil, 'ab\z', "abab\nab", 4
    assert_backward [0, 2], '\Aab', "abab\nab", 7
    assert_backward [5, 7], '^ab', "abab\nab", 7
    assert_backward [0, 2], '^ab', "abab\nab", 4
    assert_backward [3, 5], '\bab', 'ab ab', 4
    assert_backward [1, 3], '\Bab', 'xab ab', 5
  end

  def test_end_bounds
    string = "#{'a' * 3000}b"
    assert_backward [2998, 3001], 'aab\z', string, string.bytesize
    assert_backward nil, 'aab\z', string, 2997
    assert_backward [2997, 3001], 'a{2,3}ab\z', string, 2997
    assert_backward [2999, 3001], '(?:a|b)b$', string, 3000
  end

  def test_end_of_previous_match_by_each_engine
    assert_backward [1, 2], '\Ga', 'aab', 1
    assert_backward nil, '\Ga', 'aab', 2
    assert_backward [1, 2], 'a\G', 'aab', 2
    assert_backward [1, 2], 'a+\G', 'aab', 2
    assert_backward [2, 2], '\G|b', 'aab', 2
    assert_backward [2, 3], 'b|\G', 'aab', 2
  end

  def test_reverse_dfa
    string = "ad#{'a' * 3000}"
    regexp = new_regexp('a[bc]*d'.b, UTF_8)
    regexp.program(UTF_8).upgrade
    %i[auto dfa].each do |engine|
      regexp.engine = engine
      assert_equal [[0, 2]], regexp.search(string, UTF_8, string.bytesize, direction: :backward)&.to_a, engine
      assert_includes regexp.program(UTF_8).engines_used, :dfa, engine
    end
    assert_backward [0, 2], 'a[bc]*d', string, string.bytesize
    assert_backward [0, 2], '(a)[bc]*(d)', string, string.bytesize
    assert_backward nil, 'a[bc]*e', string, string.bytesize
    assert_backward [3001, 3003], 'aa\z', "a#{string}", 3001
    assert_backward nil, 'aa\z', "a#{string}", 3000
    assert_backward [1, 2], '(?<=a)d|^x', "#{string}\nx", 2
    assert_backward [3003, 3004], '(?<=a)d|^x', "#{string}\nx", 3003
  end

  def test_reverse_dfa_on_broken_bytes
    string = "\xE3\x81ad\xE3\x81\x82#{"\xFFa" * 1000}".b
    assert_backward [2, 4], 'a[bc]*d', string, string.bytesize
    assert_backward [2, 4], 'a[bc]*d', string, 2
    assert_backward [1, 4], '.+a[bc]*d', string, 2
    assert_backward [0, 4], '..a[bc]*d', string, 1
    assert_backward nil, '...a[bc]*d', string, 2
  end

  def test_memo_table_kept_across_tries
    prog = new_regexp('(?:a|ab)*c'.b, UTF_8, optimize: false).program(UTF_8)
    prog.engine = :backtrack
    prog.memo_mode = :always
    [1000, 2000].each do |n|
      assert_nil prog.search_backward('a' * n, n)
      assert_operator prog.memo_visits, :<=, (3 * n) + 1, n
    end
  end

  def test_memo_countdown_across_tries
    prog = new_regexp('(?:a|ab)*c(?:a|ab){0,8}d'.b, UTF_8, optimize: false).program(UTF_8)
    prog.engine = :backtrack
    prog.memo_mode = :auto
    [1000, 2000].each do |n|
      assert_nil prog.search_backward('a' * n, n)
      assert_predicate prog.memo_visits, :positive?, n
      assert_operator prog.memo_visits, :<=, 3 * n, n
    end
  end

  def test_memo_chunks_bounded_by_reach
    n = 65_536
    [true, false].each do |optimize|
      prog = new_regexp('(?:a|ab){4}(?<!a)'.b, UTF_8, optimize:).program(UTF_8)
      prog.engine = :backtrack
      prog.memo_mode = :always
      prog.match_options = { memo_table: :keep_all }
      prog.match_limits = prog.match_limits.with(max_memo_table_size: 12_000)
      if optimize
        assert_nil prog.search_backward('a' * n, n)
      else
        assert_raises(Naraku::Error) { prog.search_backward('a' * n, n) }
      end
    end
  end
end

NarakuImplementations.test_classes(EngineSearchBackwardTest)
