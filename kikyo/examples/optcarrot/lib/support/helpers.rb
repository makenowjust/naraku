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

    #: () -> void
    def clear = Host.array_clear(@handle)

    #: (u32 clk) -> void
    def sync(clk) = Host.sync(@handle, clk)

    #: () -> void
    def boot = Host.boot(@handle)

    #: () -> void
    def load_battery = Host.load_battery(@handle)
  end

  class NES
    #: (Host::value_t cpu, Host::value_t ppu) -> void
    def end_frame(cpu, ppu)
      if Host.hclk_target(ppu) != FOREVER_CLOCK
        Host.set_hclk_target(ppu, FOREVER_CLOCK)
        Host.draw(ppu)
      end
      Host.blank(Host.output_pixels(ppu), Host.at(Host.colors(ppu), 15))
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
      (@nmt[@io_addr & 0xfff] >> shift) & 3
    end
  end
end
