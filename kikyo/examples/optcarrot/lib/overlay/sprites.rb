# frozen_string_literal: true

# Optcarrot sprite evaluation (see ../../LICENSE.md).
# The map packs palette and priority into a single integer.
module Optcarrot
  class PPU
    def open_sprite(buffer_idx)
      flags = @sp_buffer[buffer_idx + 2]
      row = @scanline - @sp_buffer[buffer_idx]
      row ^= 15 if flags >= 128
      tile = @sp_buffer[buffer_idx + 1]
      if @sp_height == 16
        ((tile & 1) << 12) | ((tile & 0xfe) << 4) | ((row & 8) << 1) | (row & 7)
      else
        @sp_base | (tile << 4) | (row & 7)
      end
    end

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

    def evaluate_sprites_odd
      return unless @any_show

      phase = @sp_phase
      if (phase.nil? || phase < 5) && @sp_buffered >= @sp_limit
        @invalid = true
        return
      end

      unless phase
        evaluate_sprites_odd_phase_1
        return
      end

      case phase
      when 2 then evaluate_sprites_odd_phase_2
      when 3 then evaluate_sprites_odd_phase_3
      when 4 then evaluate_sprites_odd_phase_4
      when 5 then evaluate_sprites_odd_phase_5
      when 6 then evaluate_sprites_odd_phase_6
      when 7 then evaluate_sprites_odd_phase_7
      when 8 then evaluate_sprites_odd_phase_8
      when 9 then evaluate_sprites_odd_phase_9
      end
    end
  end
end
