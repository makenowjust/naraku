# frozen_string_literal: true

# APU frame sequencer, adapted from Optcarrot (see ../../LICENSE.md).
# Channel numbers follow the register blocks $4000, $4004, $4008 and $400c.
module Optcarrot
  class APU
    #: (bool half) -> void
    def tick_channels(half)
      first = Host.pulse_a(@device)
      second = Host.pulse_b(@device)
      triangle = Host.triangle(@device)
      noise = Host.noise(@device)
      clock_volume(Host.envelope(first))
      clock_volume(Host.envelope(second))
      if Host.reload(triangle)
        Host.set_reload(triangle, false) if Host.linear_counter_start(triangle)
        Host.set_linear_counter(triangle, Host.linear_counter_load(triangle))
      elsif Host.linear_counter(triangle) != 0
        Host.set_linear_counter(triangle, Host.linear_counter(triangle) - 1)
      end
      clock_volume(Host.envelope(noise))
      refresh(first, 0)
      refresh(second, 1)
      refresh(triangle, 2)
      refresh(noise, 3)
      return unless half

      clock_pitch(first, 1)
      clock_pitch(second, 0)
      clock_length(triangle) if Host.linear_counter_start(triangle)
      clock_length(noise) unless Host.looping(Host.envelope(noise))
    end

    #: (Host::value_t channel, u32 kind) -> void
    def refresh(channel, kind)
      @length_counter.count = Host.count(Host.length_counter(channel))
      @envelope.output = Host.volume(Host.envelope(channel)) unless kind == 2
      oscillator = @mixer.oscillator(kind, channel)
      oscillator.refresh(channel, @length_counter, kind == 2 ? nil : @envelope)
    end

    class Mixer
      #: (u32 kind, Host::value_t device) -> channel
      def oscillator(kind, device)
        if kind < 2
          pulse = kind.zero? ? @pulse_0 : @pulse_1
          pulse.valid_freq = Host.valid_freq(device)
          return pulse
        end
        return @noise if kind == 3

        @triangle.wave_length = Host.wave_length(device)
        @triangle.linear_counter = Host.linear_counter(device)
        @triangle
      end
    end

    class Oscillator
      #: (Host::value_t device, LengthCounter length, Envelope? envelope) -> void
      def refresh(device, length, envelope)
        @length_counter = length
        @envelope = envelope
        Host.set_active(device, active?)
      end
    end

    #: (Host::value_t channel) -> void
    def clock_length(channel)
      @length_counter.restore(Host.length_counter(channel))
      Host.set_active(channel, false) if @length_counter.clock
      @length_counter.save
    end

    #: (Host::value_t env) -> void
    def clock_volume(env)
      @envelope.restore(env)
      @envelope.clock
      @envelope.save
    end

    #: (Host::value_t pulse) -> void
    def pitch(pulse)
      wave = Host.wave_length(pulse)
      delta = Host.sweep_increase(pulse).zero? ? 0 : wave >> Host.sweep_shift(pulse) #: u32
      valid = wave >= 8 && wave + delta <= 0x7ff
      period = (wave + 1) * 2 #: u32
      Host.set_freq(pulse, Host.fixed(pulse) * period) if valid
      Host.set_valid_freq(pulse, valid)
      refresh(pulse, 0)
    end

    #: (Host::value_t pulse, u32 complement) -> void
    def clock_pitch(pulse, complement)
      clock_length(pulse) unless Host.looping(Host.envelope(pulse))
      rate = Host.sweep_rate(pulse)
      if rate != 0
        Host.set_sweep_count(pulse, Host.sweep_count(pulse) - 1)
        if Host.sweep_count(pulse).zero?
          Host.set_sweep_count(pulse, rate)
          wave = Host.wave_length(pulse)
          if wave >= 8
            delta = wave >> Host.sweep_shift(pulse)
            if Host.sweep_increase(pulse).zero?
              Host.set_wave_length(pulse, wave - delta - complement)
              pitch(pulse)
            elsif wave + delta <= 0x7ff
              Host.set_wave_length(pulse, wave + delta)
              pitch(pulse)
            end
          end
        end
      end
      return unless Host.sweep_reload(pulse)

      Host.set_sweep_reload(pulse, false)
      Host.set_sweep_count(pulse, rate)
    end
  end
end
