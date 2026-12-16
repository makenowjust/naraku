# frozen_string_literal: true

# Helpers for the translated devices (see ../LICENSE.md).
module Optcarrot
  module Host
  end

  # NES#reset uses the same interface for several Ruby-owned devices.
  class Device
    def reset = Host.reset(@handle)
    def boot = Host.boot(@handle)
    def load_battery = Host.load_battery(@handle)
  end

  class PPU
    def palette_bits
      shift = (@scroll_addr_0_4 & 2) | ((@scroll_addr_5_14 >> 4) & 4)
      (@nmt[@io_addr & 0xfff] >> shift) & 3
    end
  end

  def self.half_clock(offset) = offset / 2

  # A signed right shift rounds towards negative infinity.
  def self.filtered_sample(acc)
    if acc.negative?
      magnitude = -(acc + 1)
      partial = magnitude >> 15
      -1 - partial
    else
      positive = acc
      positive >> 15
    end
  end
end
