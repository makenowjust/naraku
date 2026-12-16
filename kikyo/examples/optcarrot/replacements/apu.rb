# frozen_string_literal: true

# Adapted from Optcarrot::APU and its Mixer (see ../LICENSE.md).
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

    def do_clock
      clk = @cpu.clk
      if @playing || @frame_irq_clock <= clk
        @cpu.save_registers
        clock = Host.apu_clock(@device)
        @cpu.load_registers
        return clock
      end

      # An idle DMC still advances its divider and output shifter.
      while @dmc_clock <= clk
        @out_shifter = (@out_shifter + 7) & 7
        @dmc_clock += @period
      end
      [@dmc_clock, @frame_irq_clock].min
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
          Host.clock_frame_counter(apu)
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
        target = Host.current_clock(Host.cpu(apu)) * Host.fixed_clock(apu)
        proceed(target)
        if Host.length(samples) < limit
          Host.clock_frame_counter(apu) if Host.frame_counter(apu) < target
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
      Host.update(apu, Host.current_clock(cpu))
      frame = Host.next_frame(cpu)
      Host.set_dmc_clock(apu, Host.dmc_clock(apu) - frame)
      irq = Host.frame_irq_clock(apu)
      Host.set_frame_irq_clock(apu, irq - frame) if irq != 0xffffffff
      elapsed = frame * Host.fixed_clock(apu)
      Host.set_rate_counter(apu, Host.rate_counter(apu) - elapsed)
      Host.set_frame_counter(apu, Host.frame_counter(apu) - elapsed)
    end
  end
end
