# frozen_string_literal: true

# CPU compatibility methods derived from Optcarrot (see ../../LICENSE.md).
module Optcarrot
  class CPU
    def fetch(addr)
      return peek_ram(addr) if addr < 0x2000
      return cartridge_fetch(addr) if @nrom && addr >= 0x8000 && addr <= 0xffff

      return read_io(addr) if @nrom

      mapped = @fetch_map.at(addr)
      return mapped[addr] if mapped.array_value

      save_registers
      value = @device.fetch(addr)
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
          ram = @device.ram
          @ram.size.times { |i| ram[i] = @ram[i] }
        end
        @device.store(addr, value)
        load_registers
      end
    end
  end
end
