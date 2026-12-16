# frozen_string_literal: true

# Adapted from Optcarrot's PPU::TILE_LUT and APU::Mixer#sample (see LICENSE.md).
module Kernels
  # @rbs!
  #   # @kikyo fields: p0 p1 p2 p3 p4 p5 p6 p7
  #   type pixels = [u8, u8, u8, u8, u8, u8, u8, u8]

  #: (u32 attr, u32 pattern, u32 bit) -> u8
  def self.pixel(attr, pattern, bit)
    color = (((pattern >> (bit + 8)) & 1) * 2) + ((pattern >> bit) & 1)
    color.zero? ? 0 : (attr & 12) | color
  end

  # @kikyo cext
  #: (u32 attr, u32 pattern) -> pixels
  def self.tile(attr, pattern)
    [
      pixel(attr, pattern, 7), pixel(attr, pattern, 6), pixel(attr, pattern, 5), pixel(attr, pattern, 4),
      pixel(attr, pattern, 3), pixel(attr, pattern, 2), pixel(attr, pattern, 1), pixel(attr, pattern, 0)
    ]
  end

  # Optcarrot's channel multiplier is 256, volume is 192.
  P_0 = 9552 * 256 * 192 * 9 #: u64
  P_1 = 8128 * 256 * 900 #: u64
  P_2 = 900 * 100 #: u64
  TND_0 = 16_367 * 256 * 192 * 5 #: u64
  TND_1 = 24_329 * 256 * 500 #: u64
  TND_2 = 500 * 100 #: u64

  # @kikyo cext
  #: (u32 dac0, u32 dac1) -> u32
  def self.mix(dac0, dac1)
    (P_0 * dac0 / (P_1 + (P_2 * dac0))) + (TND_0 * dac1 / (TND_1 + (TND_2 * dac1)))
  end
end
