# frozen_string_literal: true

require_relative 'test_helper'

class NESTest < OptcarrotTest
  def test_frame_storage_stops_growing_after_warmup
    assert NativeNES.open(ROM, &:reuses_frame_storage?)
  end

  def test_registers_after_reset_and_each_frame
    assert_predicate FRAMES, :positive?
    with_native_nes do |upstream, native|
      native.compare_registers(upstream, reset: true) do |expected, actual|
        assert_equal expected, actual, 'registers after reset'
      end
      FRAMES.times do |i|
        upstream.step
        native.compare_registers(upstream) { |expected, actual| assert_equal expected, actual, "registers at frame #{i}" }
      end
    end
  end
end
