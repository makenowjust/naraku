# frozen_string_literal: true

require_relative 'test_helper'

class PPUTest < OptcarrotTest
  def test_sprite_dma
    sprite_dma(0)
    sprite_dma(7)
  end

  def sprite_dma(offset)
    with_native_nes do |nes, native|
      nes.ppu.setup_frame
      nes.ppu.instance_variable_set(:@regs_oam, offset)
      cpu = nes.cpu
      # Exercise direct zero-page writes as well as mapped stores before DMA.
      code = [0x8d, 0x20, 0x02, 0xa9, 0x02]
      cpu.ram[0, code.size + 5] = [0xa9, 0x75, *code, 0x8d, 0x14, 0x40]
      cpu.instance_variable_set(:@_pc, 0)
      cpu.instance_variable_set(:@clk, 0)
      cpu.next_frame_clock = 11 * Optcarrot::CPU::CLK_1
      native.run_cpu(nes, dma: true) { |expected, actual| assert_equal expected, actual, 'sprite DMA' }
      assert_equal 0x75, nes.ppu.instance_variable_get(:@sp_ram)[(offset + 0x20) % 256]
    end
  end

  def test_mirrored_read
    with_native_nes do |nes, native|
      banks = nes.ppu.instance_variable_get(:@nmt_ref)
      mirror = (1..3).find { |i| banks[i].equal?(banks.first) }
      refute_nil mirror
      # Write the first bank, then read through its mirror in the same CPU run.
      writes = [[6, 0x20], [6, 0], [7, 0x56], [6, 0x20 + (mirror << 2)], [6, 0]]
      code = writes.flat_map { |port, data| [0xa9, data, 0x8d, port, 0x20] }
      code.concat([0xad, 7, 0x20] * 2) # PPUDATA buffers the first read.
      cpu = nes.cpu
      cpu.ram[0, code.size] = code
      cpu.instance_variable_set(:@_pc, 0)
      cpu.instance_variable_set(:@clk, 0)
      cpu.next_frame_clock = ((writes.size * 6) + 8) * Optcarrot::CPU::CLK_1
      native.run_cpu(nes) { |expected, actual| assert_equal expected, actual }
      assert_equal [0x56, 0x56], [cpu.instance_variable_get(:@_a), banks.first[0]]
    end
  end

  def test_background_lookups
    random = Random.new(123)
    tiles = {}.compare_by_identity
    Optcarrot::PPU::TILE_LUT.each_with_index { |row, i| tiles[row] = i }
    NativeNES.open(ROM) do |native_nes|
      %i[horizontal vertical].each do |mode|
        4.times do |page|
          banks = Array.new(2) { Array.new(1024, 0xff) }
          refs = banks.values_at(*Optcarrot::PPU::NMT_TABLE.fetch(mode))
          bytes = Array.new(1024) { random.rand(256) }
          refs[page].replace(bytes)
          renderer = Optcarrot::PPU.allocate
          renderer.instance_variable_set(:@nmt_ref, refs)
          renderer.send(:setup_lut)
          names, attrs = native_nes.background(mode, page, bytes)
          expected = renderer.instance_variable_get(:@attr_lut).flat_map do |address, row, shift|
            [address, tiles.fetch(row), shift]
          end
          assert names == renderer.instance_variable_get(:@name_lut).pack('S*'), "names for #{mode} page #{page}"
          assert attrs == expected.pack('S*'), "attributes for #{mode} page #{page}"
        end
      end
    end
  end
end
