# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require 'kagura'

class KaguraRecursionAtSamePositionTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  MESSAGE = 'recursion may come back to the same position'

  def assert_search(expected, pattern, string)
    assert_equal expected, Kagura::Regexp.new(pattern.b, UTF_8).search(string.b, UTF_8)&.to_a, pattern
  end

  def assert_compile_error(message, pattern)
    error = assert_raises(Naraku::ParseError, pattern) { Kagura::Regexp.new(pattern.b, UTF_8) }
    assert_equal message, error.message.lines.first.chomp, pattern
  end

  def test_absence_read_in_its_direction
    assert_search [[0, 2], [0, 2]], '(?<a>x\g<a>|y)(?~\g<a>)', 'xy'
    assert_compile_error "#{MESSAGE} (at span 6...11)", '(?<a>x\g<a>|y)(?<=(?~\g<a>))'
  end

  def test_absence_read_from_the_current_position
    assert_search [[0, 1], [0, 1]], '(?<a>x(?~\g<a>))', 'x'
    assert_compile_error "#{MESSAGE} (at span 8...13)", '(?<a>(?~\g<a>)x)'
  end
end
