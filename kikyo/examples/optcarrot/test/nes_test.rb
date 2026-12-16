# frozen_string_literal: true

require 'tempfile'
require_relative 'test_helper'

class NESTest < OptcarrotTest
  def test_driver_input_reaches_the_cpu_on_the_next_frame
    Tempfile.create(['controllers', '.nes']) do |file|
      # Keep strobe high and sample both A buttons into RAM at $10 and $11.
      program = [0xa9, 1, 0x8d, 0x16, 0x40, 0xad, 0x16, 0x40, 0x85, 0x10, 0xad, 0x17, 0x40, 0x85, 0x11, 0x4c, 5, 0x80]
      prg = program.pack('C*').ljust(16_384, "\0")
      prg[0x3ffc, 2] = [0x8000].pack('v')
      File.binwrite(file.path, "NES\x1a\x01".ljust(16, "\0") + prg)
      NativeNES.open(file.path) do |native|
        [[64, 64], [65, 64], [64, 65]].each_with_index do |expected, i|
          assert_equal expected, native.frame_ram(i % 2).byteslice(16, 2).bytes
        end
      end
    end
  end

  def test_bank_switching
    [[4, 8, 4], [1, 8, 4], [2, 8, 0],
     [3, 2, 4]].each do |id, prg, chr|
      Tempfile.create(['mapper', '.nes']) do |file|
        header = "NES\x1a".b + [prg, chr, id << 4].pack('CCC')
        data = Random.new(id).bytes((prg * 16_384) + (chr * 8192))
        File.binwrite(file.path, header.ljust(16, "\0") + data)
        upstream = UPSTREAM.new(['--headless', file.path])
        upstream.reset
        NativeNES.open(file.path) do |native|
          [0, 1, 2, 3, 4, 5, 6, 7, 255].each do |bank|
            writes = if id == 4
                       [[0x8000, 6 | (bank[0] << 6)], [0x8001, bank], [0x8000, 2 | (bank[1] << 7)],
                        [0x8001, bank], [0xa000, bank & 1]]
                     elsif id == 1
                       [[0x8000, 0x1c | (bank & 3)], [0xa000, bank & 7], [0xc000, 6], [0xe000, bank & 7]].flat_map do |addr, value|
                         Array.new(5) { |bit| [addr, value[bit]] }
                       end
                     else
                       [[0x8000, bank]]
                     end
            upstream.reset
            writes.each { |addr, value| upstream.cpu.store(addr, value) }
            expected = (0x8000..0xffff).map { upstream.cpu.fetch(it) }.pack('C*')
            ppu = upstream.ppu
            refs = ppu.instance_variable_get(:@nmt_ref).map { it.equal?(ppu.instance_variable_get(:@nmt_mem)[1]) ? 1 : 0 }
            assert_equal [refs, expected, ppu.instance_variable_get(:@chr_mem).pack('C*')], native.bank_mapping(writes)
          end
        end
      ensure
        upstream&.dispose
      end
    end
  end

  def test_mmc3_a12_interrupt
    Tempfile.create(['mmc3', '.nes']) do |file|
      # Enable IRQs and signal two rising edges through PPUADDR.
      code = [0x58, 0xa9, 1, 0x8d, 0, 0xc0, 0x8d, 1, 0xc0, 0x8d, 1, 0xe0]
      [0x10, 0, 0x10].each { |hi| code.push(0xa9, hi, 0x8d, 6, 0x20, 0xa9, 0, 0x8d, 6, 0x20) }
      code.push(0x4c, code.size, 0xe0)
      prg = ("\xea".b * 32_768)
      prg[0x6000, code.size] = code.pack('C*')
      # Record the interrupt and acknowledge it at $e000.
      prg[0x6100, 8] = [0xa9, 0x42, 0x85, 0x11, 0x8d, 0, 0xe0, 0x40].pack('C*')
      prg[-4, 4] = [0xe000, 0xe100].pack('v2')
      File.binwrite(file.path, "NES\x1a\x02\x00\x40".ljust(16, "\0") + prg)
      upstream = UPSTREAM.new(['--headless', file.path])
      upstream.reset
      NativeNES.open(file.path) do |native|
        3.times do
          upstream.step
          assert_equal 0x42, upstream.cpu.ram[0x11]
          assert_equal upstream.cpu.ram.pack('C*'), native.frame_ram
        end
      end
    ensure
      upstream&.dispose
    end
  end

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
