# frozen_string_literal: true

require_relative 'test_helper'

class APUTest < OptcarrotTest
  def test_oscillator_clocks
    with_native_nes do |nes, native|
      cpu = nes.cpu
      # Both pulse channels sweep down with distinct complements. Force half
      # frames through $4017 to advance the length and linear counters too.
      ports = [[0x15, 15], [0, 31], [1, 0x89], [2, 80], [3, 8], [4, 30], [5, 0x89], [6, 80], [7, 8],
               [8, 7], [10, 64], [11, 8], [12, 12], [14, 0x84], [15, 8]] + ([[0x17, 0x80]] * 3)
      code = ports.flat_map { |port, data| [0xa9, data, 0x8d, port, 0x40] }
      code.push(0xad, 0x15, 0x40) # LDA $4015
      cpu.ram[0, code.size] = code
      cpu.instance_variable_set(:@_pc, 0)
      cpu.instance_variable_set(:@clk, 0)
      cpu.next_frame_clock = ((ports.size * 6) + 4) * Optcarrot::CPU::CLK_1
      native.run_cpu(nes) { |expected, actual| assert_equal expected, actual }
      assert_same Optcarrot::APU::OSCILLATOR_CLOCKS[1], nes.apu.instance_variable_get(:@oscillator_clocks)
      assert_same Optcarrot::APU::Pulse::WAVE_FORM[0], nes.apu.instance_variable_get('@pulse_0').instance_variable_get(:@form)
      assert_same Optcarrot::APU::Noise::NEXT_BITS_6, nes.apu.instance_variable_get(:@noise).instance_variable_get(:@shifter)
      assert_equal 15, cpu.instance_variable_get(:@_a)
    end
  end

  def test_dmc_dma
    [0x0f, 0x4f, 0x8f].each { dmc_dma(it) }
  end

  def dmc_dma(control)
    with_native_nes do |nes, native|
      cpu = nes.cpu
      # Program the fastest DMC period, a one-byte sample and a midrange DAC.
      code = [control, 63, 0, 0, 16].zip([0x10, 0x11, 0x12, 0x13, 0x15]).flat_map do |data, port|
        [0xa9, data, 0x8d, port, 0x40]
      end
      cpu.ram[0, code.size + 3] = code + [0x4c, code.size, 0]
      cpu.instance_variable_set(:@_pc, 0)
      cpu.instance_variable_set(:@clk, 0)
      cpu.next_frame_clock = 2500 * Optcarrot::CPU::CLK_1
      native.run_cpu(nes) { |expected, actual| assert_equal expected, actual }
    end
  end

  def test_mixer_samples
    assert_equal channel_samples, NativeNES.open(ROM, &:samples)
  end

  def channel_samples
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    apu = nes.apu
    mixer = apu.instance_variable_get(:@mixer)
    # Exercise waveforms and decay even when a game leaves a channel silent.
    noise = apu.instance_variable_get(:@noise)
    pulse = apu.instance_variable_get('@pulse_0')
    apu.instance_variable_get(:@dmc).instance_variable_set(:@cur_sample, 0x7000)
    [true, false].flat_map do |active|
      %w[@pulse_0 @pulse_1 @triangle @noise].each_with_index do |name, i|
        channel = apu.instance_variable_get(name)
        channel.instance_variable_set(:@active, active)
        channel.instance_variable_set(:@timer, i * 12)
        channel.instance_variable_set(:@freq, 23 + (i * 7))
        channel.instance_variable_set(:@rate, 73)
        channel.instance_variable_get(:@envelope)&.instance_variable_set(:@output, 256 * (i + 1))
      end
      Optcarrot::APU::Pulse::WAVE_FORM.flat_map do |wave|
        pulse.instance_variable_set(:@form, wave)
        %w[NEXT_BITS_1 NEXT_BITS_6].flat_map do |name|
          noise.instance_variable_set(:@shifter, Optcarrot::APU::Noise.const_get(name))
          Array.new(32) { mixer.sample }
        end
      end
    end
  ensure
    nes&.dispose
  end
end
