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
    def boot = Host.boot(@handle)

    #: () -> void
    def load_battery = Host.load_battery(@handle)
  end

  class NES
    #: (Host::value_t cpu, Host::value_t ppu) -> void
    def begin_frame(cpu, ppu)
      Host.array_clear(Host.output_pixels(ppu))
      Host.set_odd_frame(ppu, !Host.odd_frame(ppu))
      if Host.hclk(ppu) == PPU::HCLOCK_DUMMY
        Host.set_vclk(ppu, (PPU::RP2C02_HVINT / PPU::RP2C02_CC) - PPU::HCLOCK_DUMMY)
        Host.set_hclk_target(ppu, PPU::RP2C02_HVINT)
        frame = PPU::RP2C02_HVSYNC_0 #: u32
      else
        Host.set_vclk(ppu, (PPU::RP2C02_HVSYNCBOOT / PPU::RP2C02_CC) - PPU::HCLOCK_BOOT)
        Host.set_hclk_target(ppu, PPU::RP2C02_HVSYNCBOOT)
        frame = PPU::RP2C02_HVSYNCBOOT
      end
      Host.set_clk_frame(cpu, frame)
      Host.set_clk_target(cpu, frame) if frame < Host.clk_target(cpu)
    end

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

      frame = Host.clk_frame(cpu)
      Host.set_clk(cpu, Host.clk(cpu) - frame)
      Host.set_clk_total(cpu, Host.clk_total(cpu) + frame)
      nmi = Host.clk_nmi(cpu)
      irq = Host.clk_irq(cpu)
      Host.set_clk_nmi(cpu, nmi - frame) if nmi != FOREVER_CLOCK
      Host.set_clk_irq(cpu, irq < frame ? 0 : irq - frame) if irq != FOREVER_CLOCK
    end
  end

  class Pad
    #: (Host::value_t pad) -> u32
    def read(pad)
      @buttons = Host.buttons(pad)
      return poll_state & 1 if Host.strobe(pad)

      @stream = Host.stream(pad)
      @stream = (@stream >> 1) | (@stream & 0x80000000)
      Host.set_stream(pad, @stream)
      @stream & 1
    end

    #: (Host::value_t pad, u32 data) -> void
    def write(pad, data)
      @buttons = Host.buttons(pad)
      @strobe = (data & 1) != 0
      Host.set_stream(pad, (poll_state << 1) | 0xfffffe00) if Host.strobe(pad) && !@strobe
      Host.set_strobe(pad, @strobe)
    end
  end

  class CPU
    #: (u32 page) -> void
    def copy_sprites(page)
      @clk += CLK_1 if (Host.clk_total(@device) + @clk) % CLK_2 != 0
      @screen.synchronize(PPU::RP2C02_CC)
      @clk += CLK_1
      ppu = Host.ppu(@device)
      oam = Host.sp_ram(ppu)
      start = page << 8
      i = 0 #: u32
      if Host.regs_oam(ppu).zero? && page < 32 && (!Host.any_show(ppu) || @clk + (CLK_1 * 512) <= PPU::RP2C02_HVINT)
        @clk += CLK_1 * 512
        while i < 256
          byte = @ram[(start & 0x7ff) + i]
          byte &= 0xe3 if (i & 3) == 2
          Host.store_byte(oam, i, byte)
          i += 1
        end
        Host.set_io_latch(ppu, Host.byte(oam, 255))
      else
        while i < 256
          Host.set_io_latch(ppu, fetch(start + i))
          @clk += CLK_1
          @screen.synchronize(PPU::RP2C02_CC)
          @clk += CLK_1
          @screen.write_oam(Host.io_latch(ppu))
          i += 1
        end
      end
    end

    #: (u32 clk) -> void
    def schedule_frame(clk)
      @clk_frame = clk
      @clk_target = clk if clk < @clk_target
    end
  end

  class PPU
    #: () -> u32
    def palette_bits
      shift = (@scroll_addr_0_4 & 2) | ((@scroll_addr_5_14 >> 4) & 4)
      (@nmt[@io_addr & 0xfff] >> shift) & 3
    end
  end

  #: (u32 offset) -> u32
  def self.half_clock(offset) = offset / 2

  # A signed right shift rounds towards negative infinity.
  #: (i64 acc) -> i64
  def self.filtered_sample(acc)
    if acc.negative?
      magnitude = -(acc + 1) #: u64
      partial = magnitude >> 15 #: i64
      -1 - partial
    else
      positive = acc #: u64
      positive >> 15
    end
  end
end
