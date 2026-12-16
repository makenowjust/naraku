# frozen_string_literal: true

# Optcarrot sprite evaluation (see ../../LICENSE.md).
module Optcarrot
  class PPU
    def evaluate_sprites_even
      @sp_latch = @sp_ram[@sp_addr & 0xff] if @any_show
    end
  end
end
