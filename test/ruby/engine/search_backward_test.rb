# frozen_string_literal: true

require_relative '../test_helper'

module EngineSearchBackwardTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS

  def search(pattern, string, start, enc = UTF_8)
    new_regexp(pattern.encode(enc.name).b, enc).search(string.encode(enc.name).b, enc, start, direction: :backward)&.to_a
  end

  def test_positions
    assert_equal [[3, 4]], search('a', 'abca', 4)
    assert_equal [[0, 1]], search('a', 'abca', 2)
    assert_equal [[3, 4]], search('a', 'abca', 10)
    assert_nil search('d', 'abca', 4)
  end

  def test_begin_of_matching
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
      prog.match_limits = { max_memo_table_size: 12_000 }
      if optimize
        assert_nil prog.search_backward('a' * n, n)
      else
        assert_raises(Naraku::Error) { prog.search_backward('a' * n, n) }
      end
    end
  end
end

NarakuImplementations.test_classes(EngineSearchBackwardTest)
