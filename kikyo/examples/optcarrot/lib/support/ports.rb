# frozen_string_literal: true

# NROM register access, adapted from Optcarrot::PPU (see ../../LICENSE.md).
module Optcarrot
  class PPU
    # @kikyo fields: behind zero color
    class Sprite
      # @rbs @behind: bool
      # @rbs @zero: bool
      # @rbs @color: u8
    end

    class SpriteMap
      # @rbs @slots: Array[Sprite?]
      # @rbs @dirty: bool

      #: () -> bool
      def clear
        @slots.size.times { |i| @slots[i] = nil }
        @dirty = true
      end

      #: (u32 x) -> Sprite?
      def [](x) = @slots[x]

      #: (u32 x, Sprite value) -> void
      def []=(x, value)
        @slots[x] = value
        @dirty = true
      end
    end

    #: () -> void
    def publish_oam
      buffer = Host.sp_ram(@device)
      256.times { |i| Host.store_byte(buffer, i, @sp_ram[i]) }
    end

    #: (u32 index, u32 data) -> void
    def set_color(index, data)
      color = (data & @coloring) | @emphasis
      @palette_ram[index] = data
      @output_color[index] = @palette[color]
    end
  end
end
