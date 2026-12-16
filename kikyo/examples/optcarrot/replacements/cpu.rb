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
