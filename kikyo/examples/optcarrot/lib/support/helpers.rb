# frozen_string_literal: true

# Helpers for the translated devices (see ../../LICENSE.md).
module Optcarrot
  # @kikyo c_header: host.h, c_prefix: host
  module Host
  end

  class Pixels
    # @rbs @handle: Host::value_t
    # @rbs @native: bool
    # @rbs @items: Array[u8]
    # @rbs @invalid: bool
    # @rbs @count: u32

    #: () -> void
    def clear = @handle.clear

    #: () -> u32
    def size = @handle.size

    #: (u32 index) -> Host::value_t
    def [](index) = @native ? Host.index(index) : @handle.at(index)

    #: (u32 index, Host::value_t pixel) -> void
    def []=(index, pixel)
      @handle.put(index, pixel)
    end

    #: (Host::value_t pixel) -> void
    def <<(pixel)
      unless @native
        @handle.push(pixel)
        return
      end
      code = pixel.index_value
      if @count >= @items.size || code >= 32
        @invalid = true
        return
      end
      @items[@count] = code
      @count += 1
    end
  end

  class CPU
    #: (u32 addr) -> u32
    def cartridge_fetch(addr)
      @nrom ? @prg[addr & 0x7fff] : @device.fetch(addr)
    end
  end

  class PPU
    #: () -> void
    def publish_oam
      buffer = @device.sp_ram
      256.times { |i| buffer[i] = @sp_ram[i] }
    end
  end
end
