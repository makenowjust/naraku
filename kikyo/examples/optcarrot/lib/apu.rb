# frozen_string_literal: true

# Adapted from Optcarrot::APU and its Mixer (see ../LICENSE.md).
module Optcarrot
  # A signed right shift rounds towards negative infinity.
  #: (i64 acc) -> i64
  def self.filtered_sample(acc)
    if acc.negative?
      magnitude = -(acc + 1) #: u64
      partial = magnitude >> 15 #: i64
      -1 - partial
    else
      positive = acc #: u64
      positive >> 15
    end
  end

  # @kikyo cext
  #: (Host::value_t mixer) -> i32
  def self.mixer_sample(mixer)
    # Each oscillator advances once. Keep Ruby's sample order.
    pulse_a = Host.channel_sample(Host.pulse_a(mixer))
    pulse_b = Host.channel_sample(Host.pulse_b(mixer))
    triangle = Host.channel_sample(Host.triangle(mixer))
    noise = Host.channel_sample(Host.noise(mixer))
    dmc = Host.channel_sample(Host.dmc(mixer))
    dac0 = pulse_a + pulse_b #: u64
    dac1 = triangle + noise + dmc #: u64
    pulse = P_0 * dac0 / (P_1 + (P_2 * dac0))
    other = TND_0 * dac1 / (TND_1 + (TND_2 * dac1))
    previous = (pulse + other) << 15 #: i64
    acc = Host.acc(mixer)
    prior = Host.prev(mixer)
    feedback = Host.feedback(mixer)
    acc -= prior
    acc += previous - (feedback * 3)
    sample = filtered_sample(acc)
    Host.set_acc(mixer, acc)
    Host.set_prev(mixer, previous)
    Host.set_feedback(mixer, sample)
    return -0x7fff if sample < -0x7fff
    return 0x7fff if sample > 0x7fff

    sample
  end

  # @kikyo cext
  #: (Host::value_t apu, i64 target) -> void
  def self.apu_proceed(apu, target)
    rate = Host.rate_counter(apu)
    return if rate >= target

    samples = Host.buffer(apu)
    limit = Host.settings_rate(apu) / 60
    mixer = Host.mixer(apu)
    interval = Host.rate_clock(apu)
    while rate < target && Host.length(samples) < limit
      Host.append_sample(samples, mixer_sample(mixer))
      Host.clock_frame_counter(apu) if Host.frame_counter(apu) <= rate
      rate += interval
    end
    Host.set_rate_counter(apu, rate)
  end

  # @kikyo cext
  #: (Host::value_t apu) -> void
  def self.apu_flush_sound(apu)
    samples = Host.buffer(apu)
    limit = Host.settings_rate(apu) / 60
    if Host.length(samples) < limit
      target = Host.current_clock(Host.cpu(apu)) * Host.fixed_clock(apu)
      apu_proceed(apu, target)
      if Host.length(samples) < limit
        Host.clock_frame_counter(apu) if Host.frame_counter(apu) < target
        mixer = Host.mixer(apu)
        Host.append_sample(samples, mixer_sample(mixer)) while Host.length(samples) < limit
      end
    end
    output = Host.output(apu)
    Host.array_clear(output)
    Host.concat(output, samples)
    Host.array_clear(samples)
  end

  # @kikyo cext
  #: (Host::value_t apu) -> void
  def self.apu_vsync(apu)
    apu_flush_sound(apu)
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
