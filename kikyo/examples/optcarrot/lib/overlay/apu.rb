# frozen_string_literal: true

# Adapted from Optcarrot::APU and its Mixer (see ../../LICENSE.md).
module Optcarrot
  class APU
    class Mixer
      def sample
        # Each oscillator advances once. Keep Ruby's sample order.
        pulse_a = @pulse_a.sample
        pulse_b = @pulse_b.sample
        triangle = @triangle.sample
        noise = @noise.sample
        dmc = @dmc.sample
        dac0 = pulse_a + pulse_b
        dac1 = triangle + noise + dmc
        pulse = P_0 * dac0 / (P_1 + (P_2 * dac0))
        other = TND_0 * dac1 / (TND_1 + (TND_2 * dac1))
        previous = (pulse + other) << 15
        acc = @acc
        prior = @prev
        feedback = @feedback
        acc -= prior
        acc += previous - (feedback * 3)
        sample = Optcarrot.filtered_sample(acc)
        @acc = acc
        @prev = previous
        @feedback = sample
        return -0x7fff if sample < -0x7fff
        return 0x7fff if sample > 0x7fff

        sample
      end
    end

    def clock_dmc(target)
      while @dmc_clock <= target
        shift_sample(Host.dmc(@device)) if @playing
        @out_shifter = (@out_shifter + 7) & 7
        @dmc_clock += @period
      end
    end

    def clock_frame_irq(target)
      @cpu.do_irq(CPU::IRQ_FRAME, @frame_irq_clock)
      repeat = Host.frame_irq_repeat(@device)
      while @frame_irq_clock <= target
        @frame_irq_clock += repeat % 3 == 2 ? 29_828 * CPU::CLK_1 : CPU::CLK_1
        repeat += 1
      end
      Host.set_frame_irq_repeat(@device, repeat)
      Host.set_frame_irq_clock(@device, @frame_irq_clock)
    end

    def clock_frame_counter
      divider = Host.frame_divider(@device)
      tick_channels(divider.odd?)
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
      @mixer.restore
      interval = Host.rate_clock(apu)
      while rate < target && Host.length(samples) < limit
        Host.append_sample(samples, @mixer.sample)
        if Host.frame_counter(apu) <= rate
          @mixer.save
          clock_frame_counter
          @mixer.restore
        end
        rate += interval
      end
      @mixer.save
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
          @mixer.restore
          Host.append_sample(samples, @mixer.sample) while Host.length(samples) < limit
          @mixer.save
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
      advance_audio(Host.clk(cpu))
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
