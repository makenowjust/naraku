# frozen_string_literal: true

# Optcarrot sprite evaluation (see ../LICENSE.md). The native phase number
# represents phase one explicitly. The shared buffers still belong to Ruby.
module Optcarrot
  class PPU
    def evaluate_sprites_even
      @sp_latch = Host.byte(@sp_ram, @sp_addr) if @any_show
    end

    def evaluate_sprites_odd
      return unless @any_show

      case @sp_phase
      when 1 then evaluate_sprites_odd_phase_1
      when 2 then evaluate_sprites_odd_phase_2
      when 3 then evaluate_sprites_odd_phase_3
      when 4 then evaluate_sprites_odd_phase_4
      when 5 then evaluate_sprites_odd_phase_5
      when 6 then evaluate_sprites_odd_phase_6
      when 7 then evaluate_sprites_odd_phase_7
      when 8 then evaluate_sprites_odd_phase_8
      when 9 then evaluate_sprites_odd_phase_9
      end
    end

    # The phase method names match upstream.
    # rubocop:disable Naming/VariableNumber
    def evaluate_sprites_odd_phase_1
      @sp_index += 1
      if @sp_latch <= @scanline && @scanline < @sp_latch + @sp_height
        @sp_addr += 1
        @sp_phase = 2
        Host.store_byte(@sp_buffer, @sp_buffered, @sp_latch)
      elsif @sp_index == 64
        @sp_addr = 0
        @sp_phase = 9
      elsif @sp_index == 2
        @sp_addr = 8
      else
        @sp_addr += 4
      end
    end

    def evaluate_sprites_odd_phase_2
      @sp_addr += 1
      @sp_phase = 3
      Host.store_byte(@sp_buffer, @sp_buffered + 1, @sp_latch)
    end

    def evaluate_sprites_odd_phase_3
      @sp_addr += 1
      @sp_phase = 4
      Host.store_byte(@sp_buffer, @sp_buffered + 2, @sp_latch)
    end

    def evaluate_sprites_odd_phase_4
      Host.store_byte(@sp_buffer, @sp_buffered + 3, @sp_latch)
      @sp_buffered += 4
      if @sp_index == 64
        @sp_addr = 0
        @sp_phase = 9
      else
        @sp_phase = @sp_buffered == @sp_limit ? 5 : 1
        if @sp_index == 2
          @sp_addr = 8
        else
          @sp_addr += 1
          @sp_zero_in_line = true if @sp_index == 1
        end
      end
    end
    # rubocop:enable Naming/VariableNumber
  end
end
