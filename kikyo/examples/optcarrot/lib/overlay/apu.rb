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
        @form = Host.at(Host.forms, (data >> 6) & 3)
      end
    end

    class Noise
      def poke_2(_addr, data)
        @apu.update
        @freq = LUT[data & 15] * @fixed
        @shifter = data[7].zero? ? Host.long_noise : Host.short_noise
        @tap = data[7].zero? ? 1 : 6
      end
    end

    def poke_4017(_addr, data)
      elapsed = @cpu.update
      elapsed += CPU::CLK_1 if @cpu.odd_clock?
      update(elapsed)
      clock_frame_irq(elapsed) if @frame_irq_clock <= elapsed
      elapsed += CPU::CLK_1
      clocks = Host.at(Host.sequences, data[7])
      Host.set_oscillator_clocks(@device, clocks)
      first = elapsed + Host.byte(clocks, 0) #: u32
      @frame_counter = first * @fixed_clock
      Host.set_frame_divider(@device, 0)
      @frame_irq_clock = data.nobits?(0xc0) ? elapsed + FRAME_CLOCKS[0] : FOREVER_CLOCK
      @frame_irq_repeat = 0
      @cpu.clear_irq(CPU::IRQ_FRAME) if data[6] != 0
      clock_oscillators(true) if data[7] != 0
    end

    def clock_frame_counter
      divider = Host.frame_divider(@device)
      clock_oscillators(divider.odd?)
      divider = (divider + 1) & 3
      Host.set_frame_divider(@device, divider)
      ticks = Host.byte(Host.oscillator_clocks(@device), divider)
      @frame_counter += ticks * @fixed_clock
    end

    def proceed(target)
      apu = @device
      samples = Host.buffer(apu)
      limit = Host.settings_rate(apu) / 60
      interval = Host.rate_clock(apu)
      while @rate_counter < target && Host.length(samples) < limit
        Host.append_sample(samples, @mixer.sample)
        clock_frame_counter if @frame_counter <= @rate_counter
        @rate_counter += interval
      end
    end

    def flush_sound
      apu = @device
      samples = Host.buffer(apu)
      limit = Host.settings_rate(apu) / 60
      if Host.length(samples) < limit
        target = @cpu.current_clock * @fixed_clock
        proceed(target)
        if Host.length(samples) < limit
          clock_frame_counter if @frame_counter < target
          Host.append_sample(samples, @mixer.sample) while Host.length(samples) < limit
        end
      end
      output = Host.output(apu)
      Host.array_clear(output)
      Host.concat(output, samples)
      Host.array_clear(samples)
    end
  end
end
