# frozen_string_literal: true

# Adapted from Optcarrot::APU and its Mixer (see ../../LICENSE.md).
module Optcarrot
  class APU
    class Oscillator
      def clock_envelope
        env = @envelope
        return unless env

        env.clock
        @active = active?
      end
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
