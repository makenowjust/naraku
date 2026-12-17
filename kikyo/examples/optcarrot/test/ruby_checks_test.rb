# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../rakelib/translate'
require_relative '../../../lib/kikyo/ruby_checks'

class OptcarrotRubyChecksTest < OptcarrotTest
  def frames
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    Array.new(3) do
      nes.step
      [nes.cpu.ram.pack('C*'), nes.ppu.output_pixels.pack('C*')]
    end
  ensure
    nes&.dispose
  end

  def test_checked_translation
    translation = OptcarrotExample.translate
    runs = [Optcarrot::CPU, Optcarrot::PPU].map { it.instance_method(:run) }
    expected = frames
    Kikyo::RubyChecks.with(translation) do
      runs.each { |method| refute_equal method, method.owner.instance_method(:run) }
      assert_equal expected, frames
    end
    runs.each { |method| assert_equal method, method.owner.instance_method(:run) }
  end
end
