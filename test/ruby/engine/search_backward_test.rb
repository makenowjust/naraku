# frozen_string_literal: true

require_relative '../test_helper'

module EngineSearchBackwardTest
  include NarakuImplementations

  def search(pattern, string, start, enc = Naraku::Encoding::UTF_8)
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
    assert_nil search('\\\\', 'ソx', 3, Naraku::Encoding::SHIFT_JIS)
    assert_equal [[0, 2]], search('ソ', 'ソソ', 1, Naraku::Encoding::SHIFT_JIS)
  end

  def test_unknown_direction
    assert_raises(ArgumentError) { new_regexp('a'.b, Naraku::Encoding::UTF_8).search('a', Naraku::Encoding::UTF_8, 0, direction: :up) }
  end
end

NarakuImplementations.test_classes(EngineSearchBackwardTest)
