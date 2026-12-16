# frozen_string_literal: true

# Adapted from Optcarrot::PPU (see ../../LICENSE.md).
module Optcarrot
  class PPU
    def run
      if @frame_end
        Host.set_hclk_target(@device, @hclk_target)
        Host.draw(@device)
        return
      end
      save_ports
      @cpu.save_registers
      Host.draw(@device)
      @cpu.load_registers
      restore_ports
    end

    # The native renderer reads the banks directly and needs no lookup cache invalidation.
    def poke_2007(_addr, data)
      update(RP2C02_CC * 4)
      addr = (@scroll_addr_0_4 | @scroll_addr_5_14) & 0x3fff
      update_vram_addr
      @io_latch = data
      if addr >= 0x3f00
        set_color(addr & 31, data)
        set_color((addr & 31) ^ 16, data) if addr.nobits?(3)
      elsif addr >= 0x2000
        bank = (addr >> 10) & 3
        @nmt_ref[bank][addr & 1023] = data
        Host.store_byte(Host.at(Host.nmt_ref(@device), bank), addr & 1023, data)
      elsif Host.chr_mem_writable(@device)
        @chr_mem[addr] = data
        Host.store_byte(Host.chr_mem(@device), addr, data)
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

    def fetch_name
      return unless @any_show

      tile = @nmt_ref[(@scroll_addr_5_14 >> 10) & 3][(@scroll_addr_0_4 + @scroll_addr_5_14) & 1023]
      row = (@scroll_addr_5_14 >> 12) & 7
      @io_pattern = (tile << 4) | row | @bg_pattern_base
    end

    def open_attr
      return unless @any_show

      @io_addr = 0x23c0 | (@scroll_addr_5_14 & 0xc00) | ((@scroll_addr_5_14 >> 4) & 0x38) | (@scroll_addr_0_4 >> 2)
      @bg_pattern_lut_fetched = TILE_LUT[palette_bits]
      update_address_line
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
