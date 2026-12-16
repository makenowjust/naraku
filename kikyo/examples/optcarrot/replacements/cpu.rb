# frozen_string_literal: true

# CPU compatibility methods derived from Optcarrot (see ../LICENSE.md).
module Optcarrot
  class CPU
    def fetch(addr)
      return @prg[addr & 0x7fff] if @nrom && addr >= 0x8000 && addr <= 0xffff

      mapped = Host.at(@fetch_map, addr)
      return Host.byte(mapped, addr) if Host.array_value(mapped)

      save_registers
      value = Host.fetch(@device, addr)
      load_registers
      value
    end

    def store(addr, value)
      if addr < 0x2000
        Host.store_byte(@ram, addr & 0x7ff, value)
      else
        save_registers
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
      Host.store_byte(@ram, 0x100 + @_sp, data)
      @_sp = (@_sp + 255) & 0xff
    end

    def pull8
      @_sp = (@_sp + 1) & 0xff
      Host.byte(@ram, 0x100 + @_sp)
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
      low = Host.byte(@ram, addr & 0xff)
      high = Host.byte(@ram, (addr + 1) & 0xff)
      @addr = low | (high << 8)
      read_write(read, write)
    end

    def ind_y(read, write)
      addr = fetch(@_pc)
      @_pc += 1
      indexed = Host.byte(@ram, addr) + @_y
      @clk += CLK_4
      high = Host.byte(@ram, (addr + 1) & 0xff)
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

    def zpg(read, write)
      @addr = fetch(@_pc)
      @_pc += 1
      @clk += CLK_3
      return unless read

      @data = Host.byte(@ram, @addr)
      @clk += CLK_2 if write
    end

    def zpg_reg(indexed, read, write)
      @addr = (indexed + fetch(@_pc)) & 0xff
      @_pc += 1
      @clk += CLK_4
      return unless read

      @data = Host.byte(@ram, @addr)
      @clk += CLK_2 if write
    end

    def store_zpg
      Host.store_byte(@ram, @addr, @data)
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
