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

      # Upstream uses @sp_visible ||= @sp_map.clear.
      #: () -> bool
      def clear # rubocop:disable Naming/PredicateMethod
        @slots.size.times { |i| @slots[i] = nil }
        true
      end

      #: (u32 x) -> Sprite?
      def [](x) = @slots[x]

      #: (u32 x, Sprite value) -> void
      def []=(x, value)
        @slots[x] = value
      end
    end
  end
end
