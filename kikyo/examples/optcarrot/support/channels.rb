# frozen_string_literal: true

module Optcarrot
  class APU
    #: (u32 elapsed) -> void
    def advance_audio(elapsed)
      target = elapsed * Host.fixed_clock(@device)
      proceed(target)
      clock_frame_counter if Host.frame_counter(@device) < target
    end

    #: (u32 target) -> void
    def advance_dma(target)
      while @dmc_clock <= target
        shift_sample(Host.dmc(@device)) if @playing
        @out_shifter = (@out_shifter + 7) & 7
        @dmc_clock += @period
      end
    end

    #: (Host::value_t dmc) -> void
    def shift_sample(dmc)
      if Host.out_active(dmc)
        buffer = Host.out_buffer(dmc)
        level = Host.out_dac(dmc) + ((buffer & 1) << 2)
        Host.set_out_buffer(dmc, buffer >> 1)
        if level > 1 && level < 130
          Host.set_out_dac(dmc, level - 2)
          advance_audio(@dmc_clock)
          sample = Host.out_dac(dmc) * CHANNEL_OUTPUT_MUL
          Host.set_cur_sample(dmc, sample)
        end
      end
      return unless @out_shifter.zero?

      @playing = Host.dma_buffered(dmc)
      Host.set_out_active(dmc, @playing)
      return unless @playing

      Host.set_dma_buffered(dmc, false)
      Host.set_out_buffer(dmc, Host.dma_buffer(dmc))
      transfer(dmc) unless Host.dma_length_counter(dmc).zero?
    end

    #: (Host::value_t dmc) -> void
    def transfer(dmc)
      address = Host.dma_address(dmc)
      Host.set_dma_buffer(dmc, @cpu.dmc_dma(address))
      Host.set_dma_address(dmc, 0x8000 | ((address + 1) & 0x7fff))
      Host.set_dma_buffered(dmc, true)
      @playing = true
      count = Host.dma_length_counter(dmc) - 1
      Host.set_dma_length_counter(dmc, count)
      return unless count.zero?

      if Host.loop(dmc)
        Host.set_dma_address(dmc, Host.regs_address(dmc))
        Host.set_dma_length_counter(dmc, Host.regs_length_counter(dmc))
      elsif Host.irq_enable(dmc)
        @cpu.do_irq(CPU::IRQ_DMC, @cpu.current_clock)
      end
    end

    #: () -> void
    def restore_clock
      dmc = Host.dmc(@device)
      @dmc_clock = Host.dmc_clock(@device)
      @frame_irq_clock = Host.frame_irq_clock(@device)
      @out_shifter = Host.out_shifter(dmc)
      @period = Host.freq(dmc)
      @playing = Host.out_active(dmc) || Host.dma_buffered(dmc)
    end

    #: () -> void
    def save_clock
      Host.set_out_shifter(Host.dmc(@device), @out_shifter)
      Host.set_dmc_clock(@device, @dmc_clock)
    end

    class Pulse
      #: (Host::value_t device) -> void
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

      #: () -> void
      def save
        Host.set_timer(@device, @timer)
        Host.set_position(@device, @step)
        Host.set_amp(@device, @amp)
      end
    end

    class Triangle
      #: () -> u64
      def wave
        @step < 16 ? @step : 31 - @step
      end

      #: (Host::value_t device) -> void
      def restore(device)
        @device = device
        @active = Host.active(device)
        @rate = Host.rate(device)
        @freq = Host.freq(device)
        @timer = Host.timer(device)
        @step = Host.position(device)
        @amp = Host.amp(device)
      end

      #: () -> void
      def save
        Host.set_timer(@device, @timer)
        Host.set_position(@device, @step)
        Host.set_amp(@device, @amp)
      end
    end

    class Noise
      #: (Host::value_t device) -> void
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

      #: () -> void
      def save
        Host.set_timer(@device, @timer)
        Host.set_bits(@device, @bits)
      end
    end

    class DMC
      #: (Host::value_t device) -> void
      def restore(device)
        @device = device
        @cur_sample = Host.cur_sample(device)
        @lin_sample = Host.lin_sample(device)
      end

      #: () -> void
      def save
        Host.set_lin_sample(@device, @lin_sample)
      end
    end

    class Mixer
      #: () -> void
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

      #: () -> void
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
