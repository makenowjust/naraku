# frozen_string_literal: true

require 'tempfile'
require_relative 'test_helper'

class NESTest < OptcarrotTest
  def test_nrom_banks
    Tempfile.create(['nrom', '.nes']) do |file|
      [1, 2].product([0, 1]).each do |prg, chr|
        header = "NES\x1a".b + [prg, chr].pack('CC')
        data = Random.new(17).bytes((prg * 16_384) + (chr * 8192))
        File.binwrite(file.path, header.ljust(16, "\0") + data)
        upstream = UPSTREAM.new(['--headless', file.path])
        upstream.reset
        NativeNES.open(file.path) do |native|
          expected = (0x8000..0xffff).map { upstream.cpu.fetch(it) }.pack('C*')
          assert_equal expected, native.memory.byteslice(2048, 32_768)
          ppu = upstream.ppu
          assert_equal [ppu.instance_variable_get(:@chr_mem_writable), ppu.instance_variable_get(:@chr_mem).pack('C*')], native.chr_memory
        end
      ensure
        upstream&.dispose
      end
    end
  end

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
