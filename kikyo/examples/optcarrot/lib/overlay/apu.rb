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

    def update(target)
      elapsed = target * Host.fixed_clock(@device)
      proceed(elapsed)
      clock_frame_counter if Host.frame_counter(@device) < elapsed
    end

    def clock_frame_counter
      divider = Host.frame_divider(@device)
      clock_oscillators(divider.odd?)
      divider = (divider + 1) & 3
      Host.set_frame_divider(@device, divider)
      ticks = Host.byte(Host.oscillator_clocks(@device), divider)
      Host.add_frame_ticks(@device, ticks * Host.fixed_clock(@device))
    end

    def proceed(target)
      apu = @device
      rate = Host.rate_counter(apu)
      return if rate >= target

      samples = Host.buffer(apu)
      limit = Host.settings_rate(apu) / 60
      interval = Host.rate_clock(apu)
      while rate < target && Host.length(samples) < limit
        Host.append_sample(samples, @mixer.sample)
        clock_frame_counter if Host.frame_counter(apu) <= rate
        rate += interval
      end
      @mixer.save unless @attached
      Host.set_rate_counter(apu, rate)
    end

    def flush_sound
      apu = @device
      samples = Host.buffer(apu)
      limit = Host.settings_rate(apu) / 60
      if Host.length(samples) < limit
        target = Host.clk(Host.cpu(apu)) * Host.fixed_clock(apu)
        proceed(target)
        if Host.length(samples) < limit
          clock_frame_counter if Host.frame_counter(apu) < target
          Host.append_sample(samples, @mixer.sample) while Host.length(samples) < limit
          @mixer.save unless @attached
        end
      end
      output = Host.output(apu)
      Host.array_clear(output)
      Host.concat(output, samples)
      Host.array_clear(samples)
    end

    def vsync
      apu = @device
      flush_sound
      cpu = Host.cpu(apu)
      update(Host.clk(cpu))
      @mixer.save unless @attached
      frame = Host.clk_frame(cpu)
      Host.set_dmc_clock(apu, Host.dmc_clock(apu) - frame)
      irq = Host.frame_irq_clock(apu)
      Host.set_frame_irq_clock(apu, irq - frame) if irq != 0xffffffff
      elapsed = frame * Host.fixed_clock(apu)
      Host.set_rate_counter(apu, Host.rate_counter(apu) - elapsed)
      Host.set_frame_counter(apu, Host.frame_counter(apu) - elapsed)
    end
  end
end
