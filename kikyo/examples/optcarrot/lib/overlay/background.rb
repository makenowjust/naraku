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
  end
end
