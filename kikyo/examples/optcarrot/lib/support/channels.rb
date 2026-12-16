# frozen_string_literal: true

module Optcarrot
  class APU
    #: () -> void
    def restore_clock
      @dmc_clock = Host.dmc_clock(@device)
      @frame_irq_repeat = Host.frame_irq_repeat(@device)
      @frame_irq_clock = Host.frame_irq_clock(@device)
      @dmc.restore_dma(Host.dmc(@device))
      @mixer.restore
    end

    #: () -> void
    def save_clock
      Host.set_frame_irq_repeat(@device, @frame_irq_repeat)
      Host.set_frame_irq_clock(@device, @frame_irq_clock)
      @dmc.save_dma
      @mixer.save
      Host.set_dmc_clock(@device, @dmc_clock)
    end

    class DMC
      #: (u32 data) -> void
      def write_dac(data)
        @out_dac = data & 127
        update
      end
    end

    class Triangle
      #: () -> u64
      def wave
        @step < 16 ? @step : 31 - @step
      end
    end

    class Mixer
      #: () -> void
      def restore
        @pulse_0.restore(Host.pulse_a(@device))
        @pulse_1.restore(Host.pulse_b(@device))
        @triangle.restore(Host.triangle(@device))
        @noise.restore(Host.noise(@device))
        @dmc.restore(Host.dmc(@device))
        @acc = Host.acc(@device)
        @prev = Host.prev(@device)
        @next = Host.feedback(@device)
      end

      #: () -> void
      def save
        @pulse_0.save
        @pulse_1.save
        @triangle.save
        @noise.save
        @dmc.save
        Host.set_acc(@device, @acc)
        Host.set_prev(@device, @prev)
        Host.set_feedback(@device, @next)
      end
    end
  end
end
