# frozen_string_literal: true

# NROM register access, adapted from Optcarrot::PPU (see ../../LICENSE.md).
module Optcarrot
  class PPU
    #: () -> void
    def publish_oam
      buffer = Host.sp_ram(@device)
      256.times { |i| Host.store_byte(buffer, i, @sp_ram[i]) }
    end

    #: (u32 index, u32 data) -> void
    def set_color(index, data)
      color = (data & @coloring) | @emphasis
      @palette_ram[index] = data
      @output_color[index] = @palette[color]
    end
  end
end
