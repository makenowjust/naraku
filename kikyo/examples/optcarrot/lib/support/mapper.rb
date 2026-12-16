# frozen_string_literal: true

# CPU compatibility methods derived from Optcarrot (see ../../LICENSE.md).
module Optcarrot
  class CPU
    #: (u32 addr) -> u32
    def mapper_read(addr)
      mapped = @fetch_map.at(addr)
      return mapped[addr] if mapped.array_value

      save_registers
      value = @device.fetch(addr)
      load_registers
      value
    end

    #: (u32 addr, u32 value) -> void
    def mapper_write(addr, value)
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
