# frozen_string_literal: true

module Optcarrot
  class APU
    def restore_clock
      dmc = Host.dmc(@device)
      @dmc_clock = Host.dmc_clock(@device)
      @frame_irq_clock = Host.frame_irq_clock(@device)
      @out_shifter = Host.out_shifter(dmc)
      @period = Host.freq(dmc)
      @playing = Host.out_active(dmc) || Host.dma_buffered(dmc)
    end

    def save_clock
      Host.set_out_shifter(Host.dmc(@device), @out_shifter)
      Host.set_dmc_clock(@device, @dmc_clock)
    end

    class Pulse
      def restore(device)
        @device = device
        @active = Host.active(device)
        @rate = Host.rate(device)
        @freq = Host.freq(device)
        @timer = Host.timer(device)
        @step = Host.position(device)
        @amp = Host.amp(device)
        @form = Host.form(device)
        @volume = Host.volume(Host.envelope(device))
      end

      def save
        Host.set_timer(@device, @timer)
        Host.set_position(@device, @step)
        Host.set_amp(@device, @amp)
      end
    end

    class Triangle
      def wave
        @step < 16 ? @step : 31 - @step
      end

      def restore(device)
        @device = device
        @active = Host.active(device)
        @rate = Host.rate(device)
        @freq = Host.freq(device)
        @timer = Host.timer(device)
        @step = Host.position(device)
        @amp = Host.amp(device)
      end

      def save
        Host.set_timer(@device, @timer)
        Host.set_position(@device, @step)
        Host.set_amp(@device, @amp)
      end
    end

    class Noise
      def restore(device)
        @device = device
        @active = Host.active(device)
        @rate = Host.rate(device)
        @freq = Host.freq(device)
        @timer = Host.timer(device)
        @bits = Host.bits(device)
        @volume = Host.volume(Host.envelope(device))
        @tap = Host.byte(Host.shifter(device), 2) == 1 ? 6 : 1
      end

      def save
        Host.set_timer(@device, @timer)
        Host.set_bits(@device, @bits)
      end
    end

    class DMC
      def restore(device)
        @device = device
        @cur_sample = Host.cur_sample(device)
        @lin_sample = Host.lin_sample(device)
      end

      def save
        Host.set_lin_sample(@device, @lin_sample)
      end
    end

    class Mixer
      def restore
        @pulse_a.restore(Host.pulse_a(@device))
        @pulse_b.restore(Host.pulse_b(@device))
        @triangle.restore(Host.triangle(@device))
        @noise.restore(Host.noise(@device))
        @dmc.restore(Host.dmc(@device))
        @acc = Host.acc(@device)
        @prev = Host.prev(@device)
        @feedback = Host.feedback(@device)
      end

      def save
        @pulse_a.save
        @pulse_b.save
        @triangle.save
        @noise.save
        @dmc.save
        Host.set_acc(@device, @acc)
        Host.set_prev(@device, @prev)
        Host.set_feedback(@device, @feedback)
      end
    end
  end
end
