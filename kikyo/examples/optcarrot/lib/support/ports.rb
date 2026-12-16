# frozen_string_literal: true

# NROM register access, adapted from Optcarrot::PPU (see ../../LICENSE.md).
module Optcarrot
  class PPU
    #: (u32 addr) -> u32
    def read_port(addr)
      return peek_3000(addr) if addr == 0x3000

      port = addr & 7
      return peek_2002(addr) if port == 2

      return peek_2004(addr) if port == 4

      if port == 7
        update(RP2C02_CC)
        index = vram_address & 0x3fff
        @io_latch = (index & 0x3f00) == 0x3f00 ? Host.byte(Host.palette_ram(@device), index & 31) & @coloring : @io_buffer
        bank = Host.at(Host.nmt_ref(@device), (index >> 10) & 3)
        @io_buffer = index >= 0x2000 ? Host.byte(bank, index & 1023) : Host.byte(Host.chr_mem(@device), index)
      end
      peek_2xxx(addr)
    end

    #: (u32 port, u32 data) -> void
    def write_port(port, data)
      case port
      when 0 then poke_2000(port, data)
      when 1 then poke_2001(port, data)
      when 2 then poke_2xxx(port, data)
      when 3 then poke_2003(port, data)
      when 4
        update(RP2C02_CC)
        write_oam(data)
      when 5
        update(RP2C02_CC)
        write_scroll(data)
      when 6 then poke_2006(port, data)
      when 7
        update(RP2C02_CC * 4)
        write_vram(data)
      end
    end

    #: (u32 data) -> void
    def write_oam(data)
      @io_latch = io_latch_mask(data)
      @sp_ram[@regs_oam] = @io_latch
      @regs_oam = (@regs_oam + 1) & 255
      @oam_dirty = true
    end

    #: (u32 page) -> void
    def transfer_sprites(page)
      @oam_dirty = true
      poke_4014(0x4014, page)
    end

    #: () -> void
    def publish_oam
      buffer = Host.sp_ram(@device)
      256.times { |i| Host.store_byte(buffer, i, @sp_ram[i]) }
    end

    #: (u32 index, u32 data) -> void
    def set_color(index, data)
      color = (data & @coloring) | @emphasis
      Host.store_byte(Host.palette_ram(@device), index, data)
      Host.put(Host.output_color(@device), index, Host.at(Host.colors(@device), color))
    end

    #: (u32 data) -> void
    def write_scroll(data)
      @io_latch = data
      @scroll_toggle = !@scroll_toggle
      if @scroll_toggle
        @scroll_latch = (@scroll_latch & 0x7fe0) | (data >> 3)
        window = Host.bg_pixels(@device)
        temp = Host.array
        i = 0 #: u32
        while i < 16
          Host.put(temp, i, Host.at(window, (i + 8 + @scroll_xfine + (data & 7)) & 15))
          i += 1
        end
        Host.array_clear(window)
        Host.concat(window, temp)
        @scroll_xfine = 8 - (data & 7)
      else
        @scroll_latch = (@scroll_latch & 0xc1f) | (((data << 2) | (data << 12)) & 0x73e0)
      end
    end

    #: () -> u32
    def vram_address
      address = @scroll_addr_0_4 | @scroll_addr_5_14
      update_vram_addr
      address
    end

    #: (u32 data) -> void
    def write_vram(data)
      @io_latch = data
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
