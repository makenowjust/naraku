# frozen_string_literal: true

# Adapted from Optcarrot::PPU (see ../../LICENSE.md).
module Optcarrot
  class PPU
    def sync(elapsed)
      return unless @hclk_target < elapsed

      @hclk_target = (elapsed / RP2C02_CC) - @vclk
      save_ports
      @cpu.save_registers
      Host.draw(@device)
      @cpu.load_registers
      restore_ports
    end

    def update_output_color
      i = 0
      while i < 32
        set_color(i, Host.byte(Host.palette_ram(@device), i))
        i += 1
      end
    end

    def update_scroll_address_line
      @name_io_addr = ((@scroll_addr_0_4 | @scroll_addr_5_14) & 0xfff) | 0x2000
    end

    def update_address_line
      return unless @a12_monitor

      Host.set_hclk(@device, @hclk)
      Host.set_vclk(@device, @vclk)
      Host.set_io_addr(@device, @io_addr)
      Host.update_address_line(@device)
    end

    def make_sure_invariants
      @name_io_addr = ((@scroll_addr_0_4 | @scroll_addr_5_14) & 0xfff) | 0x2000
      @bg_pattern_lut_fetched = palette_bits
    end

    def fetch_name
      return unless @any_show

      tile = @nmt[(@scroll_addr_0_4 + @scroll_addr_5_14) & 0xfff]
      row = (@scroll_addr_5_14 >> 12) & 7
      @io_pattern = (tile << 4) | row | @bg_pattern_base
    end

    def open_attr
      return unless @any_show

      @io_addr = 0x23c0 | (@scroll_addr_5_14 & 0xc00) | ((@scroll_addr_5_14 >> 4) & 0x38) | (@scroll_addr_0_4 >> 2)
      @bg_pattern_lut_fetched = palette_bits
      update_address_line
    end

    def preload_tiles
      return unless @any_show

      palette = @bg_pattern_lut << 2
      i = 0
      while i < 8
        shift = 7 - i
        bits = @bg_pattern >> shift
        color = (bits & 1) | ((bits >> 7) & 2)
        @bg_pixels[@scroll_xfine + i] = color.zero? ? 0 : (palette | color)
        i += 1
      end
    end

    def load_tiles
      return unless @any_show

      i = 0
      while i < 8
        low = @bg_pixels[i]
        @bg_pixels[i] = @bg_pixels[i + 8]
        @bg_pixels[i + 8] = low
        i += 1
      end
      preload_tiles
    end

    def render_pixel
      pixel = 0
      if @any_show
        pixel = @bg_pixels[@hclk % 8] if @bg_enabled
        if @sp_active
          sprite = @sp_map[@hclk]
          if sprite != 0
            behind = sprite & 32
            transparent = (pixel % 4).zero?
            @sp_zero_hit = true if !transparent && sprite >= 64 && @hclk != 255
            pixel = sprite & 31 if transparent || behind.zero?
          end
        end
      else
        address = @scroll_addr_5_14 & 0x3f00
        pixel = @scroll_addr_0_4 if address == 0x3f00
        @bg_pixels[@hclk % 8] = 0
      end
      if @count >= 61_440 || pixel >= 32
        @invalid = true
        return
      end
      @codes[@count] = pixel
      @count += 1
    end
  end
end
