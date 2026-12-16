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
      Host.copy_tile(@bg_pixels, @scroll_xfine, Host.at(@bg_pattern_lut, @bg_pattern), false) if @any_show
    end

    def load_tiles
      Host.copy_tile(@bg_pixels, @scroll_xfine, Host.at(@bg_pattern_lut, @bg_pattern), true) if @any_show
    end
  end
end
