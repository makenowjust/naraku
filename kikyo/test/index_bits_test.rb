# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'

class IndexBitsTest < Minitest::Test
  def test_constant_and_permuted_bits
    assert_equal '255U', Kikyo::CCode::IndexBits.expression([255] * 128)
    values = Array.new(256) { |i| 7 ^ ((i & 3) << 4) ^ ((i & 0xc0) >> 6) }
    assert_equal '7U ^ (((uint32_t)i & 3U) << 4) ^ (((uint32_t)i & 192U) >> 6)',
                 Kikyo::CCode::IndexBits.expression(values)
    values[-1] ^= 1
    assert_nil Kikyo::CCode::IndexBits.expression(values)
  end

  def test_literal_fallback
    [[], [0, 1, 2], [0, 3], [0, -1], [0, 1 << 32], [true, false]].each do |values|
      assert_nil Kikyo::CCode::IndexBits.expression(values)
    end
  end
end
