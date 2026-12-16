# frozen_string_literal: true

# Helpers for the translated devices (see ../../LICENSE.md).
module Optcarrot
  # @kikyo c_header: host.h, c_prefix: host
  module Host
  end

  # NES#reset uses the same interface for several Ruby-owned devices.
  class Device
    # @rbs @handle: Host::value_t

    #: () -> void
    def reset = Host.reset(@handle)

    #: (u32 clk) -> void
    def sync(clk) = Host.sync(@handle, clk)

    #: (u32 clk) -> void
    def a12_signaled(clk) = Host.a12_signaled(@handle, clk)

    #: () -> void
    def boot = Host.boot(@handle)

    #: () -> void
    def load_battery = Host.load_battery(@handle)
  end

  # Ruby arrays borrowed at the device boundary.
  class IntegerTable
    attr_accessor :handle #: Host::value_t

    #: (u32 index) -> u32
    def [](index) = Host.byte(@handle, index)

    #: (u32 index, u32 value) -> void
    def []=(index, value)
      Host.store_byte(@handle, index, value)
    end
  end

  class Pixels
    # @rbs @handle: Host::value_t
    # @rbs @native: bool
    # @rbs @items: Array[u8]
    # @rbs @invalid: bool
    # @rbs @count: u32

    #: () -> void
    def clear = Host.array_clear(@handle)

    #: () -> u32
    def size = Host.length(@handle)

    #: (u32 index) -> Host::value_t
    def [](index) = @native ? Host.index(index) : Host.at(@handle, index)

    #: (u32 index, Host::value_t pixel) -> void
    def []=(index, pixel)
      Host.put(@handle, index, pixel)
    end

    #: (Host::value_t pixel) -> void
    def <<(pixel)
      unless @native
        Host.push(@handle, pixel)
        return
      end
      code = Host.index_value(pixel)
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
      @nrom ? @prg[addr & 0x7fff] : Host.fetch(@device, addr)
    end
  end

  class NES
    #: (Host::value_t cpu, Host::value_t ppu) -> void
    def end_frame(cpu, ppu)
      Host.finish_ppu(ppu)
      Host.finish_audio(Host.apu(@device))
      unless Host.nrom(cpu)
        Host.vsync(cpu)
        Host.vsync(Host.rom(@device))
        return
      end

      Host.finish_cpu(cpu)
    end
  end

  class PPU
    #: () -> u32
    def palette_bits
      shift = (@scroll_addr_0_4 & 2) | ((@scroll_addr_5_14 >> 4) & 4)
      (@nmt_ref[(@io_addr >> 10) & 3][@io_addr & 1023] >> shift) & 3
    end
  end
end
