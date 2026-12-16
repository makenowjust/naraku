# frozen_string_literal: true

# Adapted from Optcarrot::APU and its Mixer (see ../../LICENSE.md).
module Optcarrot
  class APU
    class Oscillator
      def clock_envelope
        @envelope.clock if @envelope # rubocop:disable Style/SafeNavigation -- Kikyo does not support safe navigation.
        @active = active?
      end
    end

    class Pulse
      def poke_0(_addr, data)
        super
        @form.handle = Host.at(Host.forms, (data >> 6) & 3)
      end
    end

    class Noise
      def poke_2(_addr, data)
        @apu.update
        @freq = LUT[data & 15] * @fixed
        @shifter.handle = data[7].zero? ? Host.long_noise : Host.short_noise
      end
    end

    def poke_4017(_addr, data)
      elapsed = @cpu.update
      elapsed += CPU::CLK_1 if @cpu.odd_clock?
      update(elapsed)
      clock_frame_irq(elapsed) if @frame_irq_clock <= elapsed
      elapsed += CPU::CLK_1
      clocks = Host.at(Host.sequences, data[7])
      @oscillator_clocks.handle = clocks
      first = elapsed + Host.byte(clocks, 0) #: u32
      @frame_counter = first * @fixed_clock
      @frame_divider = 0
      @frame_irq_clock = data.nobits?(0xc0) ? elapsed + FRAME_CLOCKS[0] : FOREVER_CLOCK
      @frame_irq_repeat = 0
      @cpu.clear_irq(CPU::IRQ_FRAME) if data[6] != 0
      clock_oscillators(true) if data[7] != 0
    end
  end
end
