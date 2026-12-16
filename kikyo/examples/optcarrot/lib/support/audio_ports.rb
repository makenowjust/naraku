# frozen_string_literal: true

# Memory-mapped APU registers, adapted from Optcarrot (see ../../LICENSE.md).
module Optcarrot
  class APU
    #: (u32 target) -> void
    def frame_irq(target)
      return unless @frame_irq_clock <= target

      @cpu.do_irq(CPU::IRQ_FRAME, @frame_irq_clock)
      repeat = Host.frame_irq_repeat(@device)
      while @frame_irq_clock <= target
        @frame_irq_clock += repeat % 3 == 2 ? 29_828 * CPU::CLK_1 : CPU::CLK_1
        repeat += 1
      end
      Host.set_frame_irq_repeat(@device, repeat)
      Host.set_frame_irq_clock(@device, @frame_irq_clock)
    end

    #: (u32 kind) -> Host::value_t
    def channel_at(kind)
      return Host.pulse_a(@device) if kind.zero?
      return Host.pulse_b(@device) if kind == 1
      return Host.triangle(@device) if kind == 2

      Host.noise(@device)
    end

    #: (u32 addr, u32 data) -> void
    def write_audio(addr, data)
      port = addr & 3
      kind = addr >> 2
      if kind == 4
        write_dmc(port, data)
        return
      end
      return if port == 1 && kind >= 2

      channel = channel_at(kind)
      elapsed = @cpu.update
      delta = Host.frame_counter(@device) != elapsed * Host.fixed_clock(@device)
      latency = port == 3 || (port.zero? && kind != 2)
      advance_audio(latency ? elapsed + 1 : elapsed)
      if port.zero?
        if kind == 2
          Host.set_linear_counter_load(channel, data & 127)
          Host.set_linear_counter_start(channel, (data & 128).zero?)
        else
          env = Host.envelope(channel)
          Host.set_volume_base(env, data & 15)
          Host.set_constant(env, (data & 16) != 0)
          Host.set_looping(env, (data & 32) != 0)
          apply_volume(env)
          refresh(channel, kind)
          Host.set_form(channel, Host.at(Host.forms, (data >> 6) & 3)) if kind < 2
        end
      elsif port == 1
        write_sweep(channel, data)
      else
        write_frequency(channel, kind, port, data)
        return unless port == 3

        Host.set_restart(Host.envelope(channel), true) unless kind == 2
        length = Host.length_counter(channel)
        if delta || Host.count(length).zero?
          Host.set_count(length, Host.enabled(length) ? Host.byte(Host.lengths, data >> 3) : 0)
        end
        refresh(channel, kind)
        Host.set_position(channel, 0) if kind < 2
        Host.set_reload(channel, true) if kind == 2
      end
    end

    #: (Host::value_t channel, u32 data) -> void
    def write_sweep(channel, data)
      Host.set_sweep_increase(channel, (data & 8).zero? ? -1 : 0)
      Host.set_sweep_shift(channel, data & 7)
      Host.set_sweep_rate(channel, 0)
      if (data & 128) != 0 && (data & 7) != 0
        Host.set_sweep_rate(channel, ((data >> 4) & 7) + 1)
        Host.set_sweep_reload(channel, true)
      end
      pitch(channel)
    end

    #: (Host::value_t channel, u32 kind, u32 port, u32 data) -> void
    def write_frequency(channel, kind, port, data)
      if kind == 3
        if port == 2
          Host.set_freq(channel, Host.byte(Host.noise_periods, data & 15) * Host.fixed(channel))
          Host.set_shifter(channel, (data & 128).zero? ? Host.long_noise : Host.short_noise)
        end
        return
      end
      wave = Host.wave_length(channel)
      wave = port == 2 ? (wave & 0x700) | data : (wave & 255) | ((data & 7) << 8)
      Host.set_wave_length(channel, wave)
      if kind == 2
        period = wave + 1 #: u32
        Host.set_freq(channel, period * Host.fixed(channel))
        refresh(channel, kind)
      else
        pitch(channel)
      end
    end

    #: (u32 port, u32 data) -> void
    def write_dmc(port, data)
      dmc = Host.dmc(@device)
      case port
      when 0
        Host.set_loop(dmc, (data & 64) != 0)
        Host.set_irq_enable(dmc, (data & 128) != 0)
        @period = Host.byte(Host.dmc_periods, data & 15)
        Host.set_freq(dmc, @period)
        @cpu.clear_irq(CPU::IRQ_DMC) unless Host.irq_enable(dmc)
      when 1
        advance_audio(@cpu.update)
        Host.set_out_dac(dmc, data & 127)
        Host.set_cur_sample(dmc, (data & 127) * CHANNEL_OUTPUT_MUL)
      when 2
        Host.set_regs_address(dmc, 0xc000 | (data << 6))
      when 3
        Host.set_regs_length_counter(dmc, (data << 4) + 1)
      end
    end

    #: (u32 data) -> void
    def enable_channels(data)
      advance_audio(@cpu.update)
      kind = 0 #: u32
      while kind < 4
        channel = channel_at(kind)
        length = Host.length_counter(channel)
        enabled = (data & (1 << kind)) != 0
        Host.set_enabled(length, enabled)
        Host.set_count(length, 0) unless enabled
        refresh(channel, kind)
        kind += 1
      end
      @cpu.clear_irq(CPU::IRQ_DMC)
      dmc = Host.dmc(@device)
      if (data & 16).zero?
        Host.set_dma_length_counter(dmc, 0)
      elsif Host.dma_length_counter(dmc).zero?
        Host.set_dma_length_counter(dmc, Host.regs_length_counter(dmc))
        Host.set_dma_address(dmc, Host.regs_address(dmc))
        transfer(dmc) unless Host.dma_buffered(dmc)
      end
    end

    #: () -> u32
    def status
      elapsed = @cpu.update
      frame_irq(elapsed)
      advance_audio(elapsed) if Host.frame_counter(@device) < elapsed * Host.fixed_clock(@device)
      flags = @cpu.clear_irq(CPU::IRQ_FRAME)
      kind = 0 #: u32
      while kind < 4
        flags |= 1 << kind if Host.count(Host.length_counter(channel_at(kind))) != 0
        kind += 1
      end
      flags |= 16 if Host.dma_length_counter(Host.dmc(@device)) != 0
      flags
    end

    #: (u32 data, bool odd) -> void
    def write_sequence(data, odd)
      elapsed = @cpu.update
      elapsed += CPU::CLK_1 if odd
      advance_audio(elapsed)
      frame_irq(elapsed)
      elapsed += CPU::CLK_1
      clocks = Host.at(Host.sequences, (data >> 7) & 1)
      Host.set_oscillator_clocks(@device, clocks)
      elapsed_first = elapsed + Host.byte(clocks, 0) #: u32
      Host.set_frame_counter(@device, elapsed_first * Host.fixed_clock(@device))
      Host.set_frame_divider(@device, 0)
      @frame_irq_clock = (data & 0xc0).zero? ? elapsed + (29_830 * CPU::CLK_1) : FOREVER_CLOCK
      Host.set_frame_irq_clock(@device, @frame_irq_clock)
      Host.set_frame_irq_repeat(@device, 0)
      @cpu.clear_irq(CPU::IRQ_FRAME) if (data & 64) != 0
      tick_channels(true) if (data & 128) != 0
    end
  end
end
