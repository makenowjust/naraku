# frozen_string_literal: true

# Adapted from Optcarrot::PPU (see ../../LICENSE.md).
module Optcarrot
  class PPU
    def run
      if @frame_end
        @device.hclk_target = @hclk_target
        @device.draw
        return
      end
      save_ports
      @cpu.save_registers
      @device.draw
      @cpu.load_registers
      restore_ports
    end
  end
end
