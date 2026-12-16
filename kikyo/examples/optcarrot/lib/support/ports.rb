# frozen_string_literal: true

# NROM register access, adapted from Optcarrot::PPU (see ../../LICENSE.md).
module Optcarrot
  class PPU
    #: (u32 setup) -> void
    def synchronize(setup)
      elapsed = @cpu.update + setup #: u32
      return if Host.hclk_target(@device) >= elapsed

      Host.set_hclk_target(@device, (elapsed / RP2C02_CC) - Host.vclk(@device))
      @cpu.save_registers
      Host.draw(@device)
      @cpu.load_registers
    end

    #: (u32 addr) -> u32
    def read_port(addr)
      ppu = @device
      port = addr & 7
      if port == 2
        synchronize(RP2C02_CC)
        status = Host.io_latch(ppu) & 31
        status |= 128 if Host.vblank(ppu)
        status |= 64 if Host.sp_zero_hit(ppu)
        status |= 32 if Host.sp_overflow(ppu)
        Host.set_scroll_toggle(ppu, false)
        Host.set_vblanking(ppu, false)
        Host.set_vblank(ppu, false)
        Host.set_io_latch(ppu, status)
      elsif port == 4
        if !Host.any_show(ppu) || @cpu.current_clock + RP2C02_HSYNC >= @cpu.next_frame_clock
          Host.set_io_latch(ppu, Host.byte(Host.sp_ram(ppu), Host.regs_oam(ppu)))
        else
          synchronize(RP2C02_CC)
          Host.set_io_latch(ppu, Host.sp_latch(ppu))
        end
      elsif port == 7
        synchronize(RP2C02_CC)
        index = vram_address & 0x3fff
        data = Host.io_buffer(ppu)
        data = Host.byte(Host.palette_ram(ppu), index & 31) & Host.coloring(ppu) if (index & 0x3f00) == 0x3f00
        Host.set_io_latch(ppu, data)
        bank = Host.at(Host.nmt_ref(ppu), (index >> 10) & 3)
        Host.set_io_buffer(ppu, index >= 0x2000 ? Host.byte(bank, index & 1023) : Host.byte(Host.chr_mem(ppu), index))
      elsif addr == 0x3000
        synchronize(RP2C02_CC)
      end
      Host.io_latch(ppu)
    end

    #: (u32 port, u32 data) -> void
    def write_port(port, data)
      ppu = @device
      synchronize(port == 7 ? RP2C02_CC * 4 : RP2C02_CC) unless port == 2
      Host.set_io_latch(ppu, data)
      case port
      when 0 then write_control(data)
      when 1 then write_mask(data)
      when 3 then Host.set_regs_oam(ppu, data)
      when 4 then write_oam(data)
      when 5, 6 then write_scroll(port, data)
      when 7 then write_vram(data)
      end
    end

    #: (u32 data) -> void
    def write_oam(data)
      ppu = @device
      index = Host.regs_oam(ppu)
      data &= 0xe3 if (index & 3) == 2
      data = 255 if Host.scanline(ppu) != SCANLINE_VBLANK && Host.any_show(ppu)
      Host.set_io_latch(ppu, data)
      Host.store_byte(Host.sp_ram(ppu), index, data)
      Host.set_regs_oam(ppu, (index + 1) & 255)
    end

    #: (u32 data) -> void
    def write_control(data)
      ppu = @device
      Host.set_scroll_latch(ppu, (Host.scroll_latch(ppu) & 0x73ff) | ((data & 3) << 10))
      Host.set_vram_addr_inc(ppu, (data & 4).zero? ? 1 : 32)
      Host.set_sp_base(ppu, (data & 8) << 9)
      Host.set_bg_pattern_base(ppu, (data & 16) << 8)
      Host.set_bg_pattern_base_15(ppu, (data & 16) << 11)
      Host.set_sp_height(ppu, (data & 32).zero? ? 8 : 16)
      Host.set_pattern_end(ppu, (data & 40).zero? ? 0xff0 : 0x1ff0)
      enable = (data & 128) != 0
      if enable && Host.vblank(ppu) && !Host.need_nmi(ppu)
        clock = @cpu.current_clock + RP2C02_CC
        @cpu.do_nmi(clock) if clock < RP2C02_HVINT
      end
      Host.set_need_nmi(ppu, enable)
    end

    #: (u32 data) -> void
    def write_mask(data)
      restore
      @bg_show = (data & 8) != 0
      @sp_show = (data & 16) != 0
      @bg_show_edge = @bg_show && (data & 2) != 0
      @sp_show_edge = @sp_show && (data & 4) != 0
      previous = @any_show
      @any_show = @bg_show || @sp_show
      if @hclk < 8 || @hclk >= 248
        update_enabled_flags_edge
      else
        update_enabled_flags
      end
      update_scroll_address_line if previous && !@any_show
      save
      Host.set_bg_show(@device, @bg_show)
      Host.set_sp_show(@device, @sp_show)
      Host.set_bg_show_edge(@device, @bg_show_edge)
      Host.set_sp_show_edge(@device, @sp_show_edge)
      Host.set_any_show(@device, @any_show)
      Host.set_coloring(@device, (data & 1).zero? ? 63 : 48)
      Host.set_emphasis(@device, (data & 0xe0) << 1)
      i = 0 #: u32
      while i < 32
        set_color(i, Host.byte(Host.palette_ram(@device), i))
        i += 1
      end
    end

    #: (u32 index, u32 data) -> void
    def set_color(index, data)
      color = (data & Host.coloring(@device)) | Host.emphasis(@device)
      Host.store_byte(Host.palette_ram(@device), index, data)
      Host.put(Host.output_color(@device), index, Host.at(Host.colors(@device), color))
    end

    #: (u32 port, u32 data) -> void
    def write_scroll(port, data)
      ppu = @device
      latch = Host.scroll_latch(ppu)
      first = !Host.scroll_toggle(ppu)
      Host.set_scroll_toggle(ppu, first)
      if port == 5
        if first
          latch = (latch & 0x7fe0) | (data >> 3)
          fine = 8 - (data & 7) #: u32
          window = Host.bg_pixels(ppu)
          temp = Host.array
          i = 0 #: u32
          while i < 16
            Host.put(temp, i, Host.at(window, (i + 8 + Host.scroll_xfine(ppu) + (data & 7)) & 15))
            i += 1
          end
          Host.array_clear(window)
          Host.concat(window, temp)
          Host.set_scroll_xfine(ppu, fine)
        else
          latch = (latch & 0xc1f) | (((data << 2) | (data << 12)) & 0x73e0)
        end
      elsif first
        latch = (latch & 255) | ((data & 63) << 8)
      else
        latch = (latch & 0x7f00) | data
        Host.set_scroll_addr_0_4(ppu, latch & 31)
        Host.set_scroll_addr_5_14(ppu, latch & 0x7fe0)
        Host.set_name_io_addr(ppu, (latch & 0xfff) | 0x2000)
      end
      Host.set_scroll_latch(ppu, latch)
    end

    #: () -> u32
    def vram_address
      ppu = @device
      @vram_addr_inc = Host.vram_addr_inc(ppu)
      @any_show = Host.any_show(ppu)
      @scanline = Host.scanline(ppu)
      @scroll_addr_0_4 = Host.scroll_addr_0_4(ppu)
      @scroll_addr_5_14 = Host.scroll_addr_5_14(ppu)
      address = @scroll_addr_0_4 | @scroll_addr_5_14
      update_vram_addr
      Host.set_scroll_addr_0_4(ppu, @scroll_addr_0_4)
      Host.set_scroll_addr_5_14(ppu, @scroll_addr_5_14)
      Host.set_name_io_addr(ppu, @name_io_addr)
      address
    end

    #: (u32 data) -> void
    def write_vram(data)
      addr = vram_address & 0x3fff
      if addr >= 0x3f00
        set_color(addr & 31, data)
        set_color((addr & 31) ^ 16, data) if (addr & 3).zero?
      elsif addr >= 0x2000
        bank = Host.at(Host.nmt_ref(@device), (addr >> 10) & 3)
        Host.store_byte(bank, addr & 1023, data)
      elsif Host.chr_mem_writable(@device)
        Host.store_byte(Host.chr_mem(@device), addr, data)
      end
    end
  end
end
