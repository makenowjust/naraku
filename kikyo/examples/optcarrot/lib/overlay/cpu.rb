# frozen_string_literal: true

# CPU compatibility methods derived from Optcarrot (see ../../LICENSE.md).
module Optcarrot
  class CPU
    # DMC addresses are always in the cartridge window, never device I/O.
    def dmc_dma(addr)
      @clk += CLK_3
      data = @nrom ? @prg[addr & 0x7fff] : Host.fetch(@device, addr)
      @clk += CLK_1
      data
    end

    def fetch(addr)
      return @ram[addr & 0x7ff] if addr < 0x2000
      return @prg[addr & 0x7fff] if @nrom && addr >= 0x8000 && addr <= 0xffff

      return @screen.read_port(addr) if @nrom && addr < 0x4000

      if @nrom && (addr & 0xfffffffe) == 0x4016
        update
        return @pad.read(Host.at(@pads, addr - 0x4016)) | 0x40
      end

      return @apu.status if @nrom && addr == 0x4015
      return peek_nop(addr) if @nrom

      mapped = Host.at(@fetch_map, addr)
      return Host.byte(mapped, addr) if Host.array_value(mapped)

      save_registers
      value = Host.fetch(@device, addr)
      load_registers
      value
    end

    def store(addr, value)
      if addr < 0x2000
        @ram[addr & 0x7ff] = value
      elsif @nrom && addr < 0x4000
        @screen.write_port(addr & 7, value)
      elsif @nrom && addr < 0x4014
        @apu.write_audio(addr - 0x4000, value)
      elsif @nrom && addr == 0x4014
        copy_sprites(value)
      elsif @nrom && addr == 0x4015
        @apu.enable_channels(value)
      elsif @nrom && addr == 0x4017
        @apu.write_sequence(value, (Host.clk_total(@device) + @clk) % CLK_2 != 0)
      elsif @nrom && addr == 0x4016
        @pad.write(Host.at(@pads, 0), value)
        @pad.write(Host.at(@pads, 1), value)
      elsif !@nrom
        save_registers
        # The PPU can read a complete RAM page during a sprite DMA.
        if addr == 0x4014 && value < 0x20
          page = (value & 7) << 8
          index = 0
          ram = Host.ram(@device)
          while index < 256
            Host.store_byte(ram, page + index, @ram[page + index])
            index += 1
          end
        end
        Host.store(@device, addr, value)
        load_registers
      end
    end

    def peek16(addr)
      low = fetch(addr)
      high = fetch(addr + 1)
      low | (high << 8)
    end

    def pull16
      low = pull8
      high = pull8
      low | (high << 8)
    end

    def _rti
      @clk += CLK_6
      packed = pull8
      @_pc = pull16
      flags_unpack(packed)
      @clk_irq = FOREVER_CLOCK
      @clk_irq = @clk_target = 0 if @irq_flags != 0 && @_p_i.zero?
    end

    def _sbx
      left = @_a & @_x
      @_p_c = left >= @data ? 1 : 0
      @data = left >= @data ? left - @data : 0xffffffff - (@data - left) + 1
      @_p_nz = @_x = @data & 0xff
    end
  end
end
