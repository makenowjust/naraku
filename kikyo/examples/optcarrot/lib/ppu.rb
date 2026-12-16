# frozen_string_literal: true

# Optcarrot::PPU#render_pixel, adapted from upstream (see ../LICENSE.md).
module Optcarrot
  #: (Host::value_t ppu, u32 hclk, bool show, bool bg, bool active, Host::value_t, Host::value_t, Host::value_t, Host::value_t) -> void
  def self.render_pixel(ppu, hclk, show, bg, active, background, sprites, colors, output)
    pixel = 0 #: u32
    if show
      pixel = Host.byte(background, hclk % 8) if bg
      if active
        sprite = Host.at(sprites, hclk)
        if Host.present(sprite)
          if (pixel % 4).zero?
            pixel = Host.byte(sprite, 2)
          else
            Host.set_sp_zero_hit(ppu, true) if Host.present(Host.at(sprite, 1)) && hclk != 255
            pixel = Host.byte(sprite, 2) unless Host.present(Host.at(sprite, 0))
          end
        end
      end
    else
      address = Host.scroll_addr_5_14(ppu) & 0x3f00
      pixel = Host.scroll_addr_0_4(ppu) if address == 0x3f00
      Host.store_byte(background, hclk % 8, 0)
    end
    Host.append(output, Host.at(colors, pixel))
  end
end
