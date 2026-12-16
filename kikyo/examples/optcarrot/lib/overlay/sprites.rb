# frozen_string_literal: true

# Optcarrot sprite evaluation (see ../../LICENSE.md).
# The map packs palette and priority into a single integer.
module Optcarrot
  class PPU
    def load_sprite(pat0, pat1, buffer_idx)
      flags = @sp_buffer[buffer_idx + 2]
      x_base = @sp_buffer[buffer_idx + 3] & 0xff
      priority = flags & 32
      priority |= 64 if buffer_idx.zero? && @sp_zero_in_line
      base = 16 | ((flags & 3) << 2) | priority
      flip = flags & 64
      unless @sp_visible
        dx = 0
        while dx < 264
          @sp_map[dx] = 0
          dx += 1
        end
        @sp_visible = true
      end
      dx = 0
      while dx < 8
        x = x_base + dx
        shift = flip.zero? ? 7 - dx : dx
        color = ((pat0 >> shift) & 1) | (((pat1 >> shift) & 1) << 1)
        @sp_map[x] = base | color if @sp_map[x].zero? && color != 0
        dx += 1
      end
      @map_dirty = true
      @sp_active = @sp_enabled
    end

    def evaluate_sprites_even
      @sp_latch = @sp_ram[@sp_addr & 0xff] if @any_show
    end
  end
end
