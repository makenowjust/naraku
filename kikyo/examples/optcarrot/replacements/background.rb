# frozen_string_literal: true

# Adapted from Optcarrot::PPU (see ../LICENSE.md).
module Optcarrot
  class PPU
    def update_address_line
      return unless @a12_monitor

      Host.set_io_addr(@device, @io_addr)
      Host.update_address_line(@device)
    end

    def fetch_name
      return unless @any_show

      @io_pattern = Host.byte(@name_lut, @scroll_addr_0_4 + @scroll_addr_5_14 + @bg_pattern_base_15)
    end

    def open_attr
      return unless @any_show

      entry = Host.at(@attr_lut, @scroll_addr_0_4 + @scroll_addr_5_14)
      @io_addr = Host.byte(entry, 0)
      @bg_pattern_lut_fetched = Host.at(entry, 1)
      update_address_line
    end

    # rubocop:disable Naming/VariableNumber
    def fetch_bg_pattern_0
      @bg_pattern = Host.byte(@chr_mem, @io_addr & 0x1fff) if @any_show
    end

    def fetch_bg_pattern_1
      @bg_pattern |= Host.byte(@chr_mem, @io_addr & 0x1fff) * 0x100 if @any_show
    end
    # rubocop:enable Naming/VariableNumber

    def preload_tiles
      return unless @any_show

      # Pattern 255 is all colour one. Its top bits identify the palette.
      palette = Host.byte(Host.at(@bg_pattern_lut, 255), 0) & 12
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
          sprite = Host.at(@sp_map, @hclk)
          if Host.present(sprite)
            if (pixel % 4).zero?
              pixel = Host.byte(sprite, 2)
            else
              Host.set_sp_zero_hit(@device, true) if Host.present(Host.at(sprite, 1)) && @hclk != 255
              pixel = Host.byte(sprite, 2) unless Host.present(Host.at(sprite, 0))
            end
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
