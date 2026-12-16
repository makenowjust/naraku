# frozen_string_literal: true

# Helpers for the translated devices (see ../LICENSE.md).
module Optcarrot
  module Host
  end

  # NES#reset uses the same interface for several Ruby-owned devices.
  class Device
    def reset = Host.reset(@handle)
    def boot = Host.boot(@handle)
    def load_battery = Host.load_battery(@handle)
  end

  def self.half_clock(offset) = offset / 2

  # A signed right shift rounds towards negative infinity.
  def self.filtered_sample(acc)
    if acc.negative?
      magnitude = -(acc + 1)
      partial = magnitude >> 15
      -1 - partial
    else
      positive = acc
      positive >> 15
    end
  end

  def self.render_pixel(ppu, hclk, show, bg, active, background, sprites, colors, output)
    pixel = 0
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
