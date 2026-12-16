# frozen_string_literal: true

# CPU compatibility methods derived from Optcarrot (see ../../LICENSE.md).
module Optcarrot
  class CPU
    def fetch(addr)
      return peek_ram(addr) if addr < 0x2000
      return @prg[addr & 0x7fff] if @nrom && addr >= 0x8000 && addr <= 0xffff

      return read_io(addr) if @nrom

      mapped = Host.at(@fetch_map, addr)
      return Host.byte(mapped, addr) if Host.array_value(mapped)

      save_registers
      value = Host.fetch(@device, addr)
      load_registers
      value
    end

    def store(addr, value)
      if addr < 0x2000
        poke_ram(addr, value)
      elsif @nrom
        write_io(addr, value)
      else
        save_registers
        # Stack and zero-page instructions also write RAM directly.
        if addr == 0x4014
          ram = Host.ram(@device)
          @ram.size.times { |i| Host.store_byte(ram, i, @ram[i]) }
        end
        Host.store(@device, addr, value)
        load_registers
      end
    end
  end
end
