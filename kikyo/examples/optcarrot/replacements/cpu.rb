# frozen_string_literal: true

# CPU compatibility methods derived from Optcarrot (see ../LICENSE.md).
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

    def push8(data)
      @ram[0x100 + (@_sp & 0xff)] = data
      @_sp = (@_sp + 255) & 0xff
    end

    def pull16
      low = pull8
      high = pull8
      low | (high << 8)
    end

    def abs_reg(indexed, read, write)
      i = indexed + fetch(@_pc)
      @addr = ((fetch(@_pc + 1) << 8) + i) & 0xffff
      @clk += CLK_3 unless write
      carry = i & 0x100
      if write || carry != 0
        fetch((@addr + 0x10000 - (i & 0x100)) & 0xffff)
        @clk += write ? CLK_4 : CLK_1
      end
      read_write(read, write)
      @_pc += 2
    end

    def ind_x(read, write)
      addr = fetch(@_pc) + @_x
      @_pc += 1
      @clk += CLK_5
      low = @ram[addr & 0xff]
      high = @ram[(addr + 1) & 0xff]
      @addr = low | (high << 8)
      read_write(read, write)
    end

    def ind_y(read, write)
      addr = fetch(@_pc)
      @_pc += 1
      indexed = @ram[addr & 0xff] + @_y
      @clk += CLK_4
      high = @ram[(addr + 1) & 0xff]
      @addr = (high << 8) + indexed
      if write
        @clk += CLK_1
        fetch(@addr - (indexed & 0x100))
      else
        @addr &= 0xffff
        carry = indexed & 0x100
        if carry != 0
          fetch((@addr + 0xff00) & 0xffff)
          @clk += CLK_1
        end
      end
      read_write(read, write)
    end

    def flags_pack
      flags = ((@_p_nz | (@_p_nz >> 1)) & 0x80) | @_p_c | @_p_i | @_p_d | 0x20
      flags |= 2 if (@_p_nz % 256).zero?
      flags |= 0x40 if @_p_v != 0
      flags
    end

    def flags_unpack(f)
      @_p_nz = ((f ^ 2) & 2) | ((f & 0x80) << 1)
      @_p_c = f & 1
      @_p_v = f & 0x40
      @_p_i = f & 4
      @_p_d = f & 8
    end

    def _rti
      @clk += CLK_6
      packed = pull8
      @_pc = pull16
      flags_unpack(packed)
      @clk_irq = FOREVER_CLOCK
      @clk_irq = @clk_target = 0 if @irq_flags != 0 && @_p_i.zero?
    end

    def _jam
      @_pc = (@_pc + 0xffff) & 0xffff
      @clk += CLK_2
      return if @jammed

      @jammed = true
      @clk_nmi = @clk_irq = FOREVER_CLOCK
      @irq_flags = 0
    end

    def _arr
      @_a = ((@data & @_a) >> 1) | (@_p_c << 7)
      @_p_nz = @_a
      @_p_c = (@_a >> 6) & 1
      @_p_v = @_p_c ^ ((@_a >> 5) & 1)
    end

    def _dcp
      @data = (@data + 255) & 0xff
      _cmp
    end

    def _sbx
      left = @_a & @_x
      @_p_c = left >= @data ? 1 : 0
      @data = left >= @data ? left - @data : 0xffffffff - (@data - left) + 1
      @_p_nz = @_x = @data & 0xff
    end

    def _adc
      add_with_carry(@data)
    end

    def _sbc
      add_with_carry(@data ^ 0xff)
    end

    def _bit
      @_p_nz = (@data & 0x80) << 1
      masked = @data & @_a
      @_p_nz |= 1 if masked != 0
      @_p_v = @data & 0x40
    end

    def _dec
      @data = @_p_nz = (@data + 255) & 0xff
    end

    def _dex
      @clk += CLK_2
      @data = @_p_nz = @_x = (@_x + 255) & 0xff
    end

    def _dey
      @clk += CLK_2
      @data = @_p_nz = @_y = (@_y + 255) & 0xff
    end

    def branch(cond)
      if cond
        tmp = @_pc + 1
        rel = fetch(@_pc)
        delta = rel < 128 ? rel : rel | 0xff00
        @_pc = (tmp + delta) & 0xffff
        @clk += (tmp & 0x100) == (@_pc & 0x100) ? CLK_3 : CLK_4
      else
        @_pc += 1
        @clk += CLK_2
      end
    end

    def _cmp
      compare(@_a)
    end

    def _cpx
      compare(@_x)
    end

    def _cpy
      compare(@_y)
    end
  end
end
