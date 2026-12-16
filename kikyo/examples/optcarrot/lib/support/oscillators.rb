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
      active = Host.count(Host.length_counter(channel)) != 0
      if kind == 2
        active = active && Host.linear_counter(channel) != 0 && Host.wave_length(channel) >= 3
      else
        active = false if Host.volume(Host.envelope(channel)).zero?
        active = false if kind < 2 && !Host.valid_freq(channel)
      end
      Host.set_active(channel, active)
    end

    #: (Host::value_t channel) -> void
    def clock_length(channel)
      length = Host.length_counter(channel)
      n = Host.count(length)
      return if n.zero?

      Host.set_count(length, n - 1)
      Host.set_active(channel, false) if n == 1
    end

    #: (Host::value_t env) -> void
    def apply_volume(env)
      level = Host.constant(env) ? Host.volume_base(env) : Host.level(env)
      Host.set_volume(env, level * CHANNEL_OUTPUT_MUL)
    end

    #: (Host::value_t env) -> void
    def clock_volume(env)
      if Host.restart(env)
        Host.set_restart(env, false)
        Host.set_level(env, 15)
      elsif Host.count(env) != 0
        Host.set_count(env, Host.count(env) - 1)
        return
      elsif Host.level(env) != 0 || Host.looping(env)
        Host.set_level(env, (Host.level(env) + 15) & 15)
      end
      Host.set_count(env, Host.volume_base(env))
      apply_volume(env)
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
