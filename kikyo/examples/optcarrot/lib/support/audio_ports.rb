# frozen_string_literal: true

# Memory-mapped APU registers, adapted from Optcarrot (see ../../LICENSE.md).
module Optcarrot
  class APU
    #: (u32 kind) -> channel
    def channel_at(kind)
      return @pulse_0 if kind.zero?
      return @pulse_1 if kind == 1
      return @triangle if kind == 2

      @noise
    end

    #: (u32 addr, u32 data) -> void
    def write_audio(addr, data)
      port = addr & 3
      kind = addr >> 2
      if kind == 4
        case port
        when 0 then @dmc.poke_0(addr, data)
        when 1
          update(@cpu.update)
          @dmc.write_dac(data)
        when 2 then @dmc.poke_2(addr, data)
        when 3 then @dmc.poke_3(addr, data)
        end
        return
      end
      return if port == 1 && kind >= 2

      channel = channel_at(kind)
      elapsed = @cpu.update
      delta = Host.frame_counter(@device) != elapsed * Host.fixed_clock(@device)
      latency = port == 3 || (port.zero? && kind != 2)
      update(latency ? elapsed + 1 : elapsed)
      channel.write_port(port, data, delta)
    end

    class Oscillator
      #: (u32 data, bool delta) -> void
      def write_length(data, delta)
        @length_counter.write(data >> 3, delta)
        @active = active?
      end
    end

    class Pulse
      #: (u32 port, u32 data, bool delta) -> void
      def write_port(port, data, delta)
        case port
        when 0
          @envelope.write(data)
          @active = active?
          @form = Host.at(Host.forms, (data >> 6) & 3)
        when 1
          @sweep_increase = data[3].zero? ? -1 : 0
          @sweep_shift = data & 7
          @sweep_rate = 0
          if data[7] == 1 && @sweep_shift.positive?
            @sweep_rate = ((data >> 4) & 7) + 1
            @sweep_reload = true
          end
          update_freq
        else
          @wave_length = port == 2 ? (@wave_length & 0x700) | data : (@wave_length & 255) | ((data & 7) << 8)
          update_freq
          if port == 3
            @envelope.reset_clock
            write_length(data, delta)
            @step = 0
          end
        end
      end
    end

    class Triangle
      #: (u32 port, u32 data, bool delta) -> void
      def write_port(port, data, delta)
        if port.zero?
          @linear_counter_load = data & 127
          @linear_counter_start = data[7].zero?
        else
          @wave_length = port == 2 ? (@wave_length & 0x700) | data : (@wave_length & 255) | ((data & 7) << 8)
          update_freq
          if port == 3
            write_length(data, delta)
            @status = :reload
          end
        end
      end
    end

    class Noise
      #: (u32 port, u32 data, bool delta) -> void
      def write_port(port, data, delta)
        case port
        when 0
          @envelope.write(data)
          @active = active?
        when 2
          @freq = Host.byte(Host.noise_periods, data & 15) * @fixed
          @shifter = data[7].zero? ? Host.long_noise : Host.short_noise
          @tap = data[7].zero? ? 1 : 6
        when 3
          @envelope.reset_clock
          write_length(data, delta)
        end
      end
    end

    #: (u32 data) -> void
    def enable_channels(data)
      update(@cpu.update)
      kind = 0 #: u32
      while kind < 4
        channel_at(kind).enable((data & (1 << kind)) != 0)
        kind += 1
      end
      @dmc.enable(data[4] != 0)
    end

    #: () -> u32
    def status
      elapsed = @cpu.update
      clock_frame_irq(elapsed) if @frame_irq_clock <= elapsed
      update(elapsed) if Host.frame_counter(@device) < elapsed * Host.fixed_clock(@device)
      flags = @cpu.clear_irq(CPU::IRQ_FRAME)
      kind = 0 #: u32
      while kind < 4
        flags |= 1 << kind if channel_at(kind).status
        kind += 1
      end
      flags |= 16 if @dmc.status
      flags
    end

    #: (u32 data, bool odd) -> void
    def write_sequence(data, odd)
      elapsed = @cpu.update
      elapsed += CPU::CLK_1 if odd
      update(elapsed)
      clock_frame_irq(elapsed) if @frame_irq_clock <= elapsed
      elapsed += CPU::CLK_1
      clocks = Host.at(Host.sequences, (data >> 7) & 1)
      Host.set_oscillator_clocks(@device, clocks)
      elapsed_first = elapsed + Host.byte(clocks, 0) #: u32
      Host.set_frame_counter(@device, elapsed_first * Host.fixed_clock(@device))
      Host.set_frame_divider(@device, 0)
      @frame_irq_clock = (data & 0xc0).zero? ? elapsed + (29_830 * CPU::CLK_1) : FOREVER_CLOCK
      @frame_irq_repeat = 0
      @cpu.clear_irq(CPU::IRQ_FRAME) if (data & 64) != 0
      clock_oscillators(true) if (data & 128) != 0
    end
  end
end
