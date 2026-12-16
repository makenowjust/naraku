# frozen_string_literal: true

require 'digest/sha2'
require 'minitest/autorun'
require 'open3'
require 'optcarrot'

class OptcarrotTest < Minitest::Test
  ROOT = File.expand_path('../../../build/optcarrot-upstream', __dir__)
  ROM = File.join(ROOT, 'examples/Lan_Master.nes')
  FRAMES = Integer(ENV.fetch('FRAMES', '180'))

  def snapshot(nes)
    nes.step
    registers = %w[@sp_addr @sp_index @sp_latch @sp_phase @sp_overflow @sp_buffered @sp_zero_in_line
                   @bg_enabled @sp_enabled @sp_active @scroll_addr_0_4 @scroll_addr_5_14 @name_io_addr @io_addr @io_pattern @bg_pattern]
    cpu = %w[@_pc @_a @_x @_y @_p_nz @_p_c @_p_v @_sp @_p_i @_p_d @opcode @addr @data @clk_target @clk_nmi @clk_irq]
    [audio_state(nes.apu), cpu.map { nes.cpu.instance_variable_get(it) }, registers.map { nes.ppu.instance_variable_get(it) },
     nes.ppu.instance_variable_get(:@sp_buffer).dup,
     nes.ppu.instance_variable_get(:@bg_pixels).dup, Digest::SHA256.hexdigest(nes.ppu.output_pixels.pack('S<*')),
     Digest::SHA256.hexdigest(nes.apu.output.pack('s<*')), nes.cpu.current_clock, nes.cpu.ram.pack('C*')]
  end

  def audio_state(apu)
    channels = %w[@pulse_0 @pulse_1 @triangle @noise @dmc @mixer]
    fields = %w[@timer @step @amp @bits @lin_sample @acc @prev @next]
    channels.map do |name|
      channel = apu.instance_variable_get(name)
      fields.map { channel.instance_variable_get(it) }
    end
  end

  def channel_samples
    nes = Optcarrot::NES.new(['--headless', ROM])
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
          [Array.new(32) { mixer.sample }, audio_state(apu)]
        end
      end
    end
  ensure
    nes&.dispose
  end

  def capture
    nes = Optcarrot::NES.new(['--headless', ROM])
    nes.reset
    Array.new(FRAMES) { snapshot(nes) }
  ensure
    nes&.dispose
  end

  def test_frames_and_entry_point
    assert_predicate FRAMES, :positive?
    refute_nil Optcarrot::NES.instance_method(:step).source_location
    samples = channel_samples
    reference = capture
    require_relative 'lib/optcarrot_kikyo'
    %i[initialize reset step run].each do |name|
      assert_nil Optcarrot::NES.instance_method(name).source_location, "NES##{name} must be native"
    end
    [Optcarrot::CPU, Optcarrot::PPU].each do |klass|
      assert_nil klass.instance_method(:run).source_location, "#{klass}#run must be native"
    end
    %w[current_clock next_frame_clock peek_nop peek_jam_2].each do |name|
      assert_nil Optcarrot::CPU.instance_method(name).source_location, "CPU##{name} must be native"
    end
    %i[proceed flush_sound vsync].each do |name|
      assert_nil Optcarrot::APU.instance_method(name).source_location, "APU##{name} must be native"
    end
    assert_nil Optcarrot::APU::Mixer.instance_method(:sample).source_location
    assert_equal samples, channel_samples
    capture.each_with_index { |frame, i| assert_equal reference[i], frame, "frame #{i}" }

    output, status = Open3.capture2(RbConfig.ruby, '-Ilib', '-r', File.join(__dir__, 'lib/optcarrot_kikyo'),
                                    'bin/optcarrot', '--benchmark', '--frames', FRAMES.to_s, ROM, chdir: ROOT)
    assert_predicate status, :success?
    assert_match(/^fps: \d+/, output)
    assert_match(/^checksum: \d+$/, output)
    assert_includes output.lines, "checksum: 59662\n" if FRAMES == 180

    nes = Optcarrot::NES.new(video: :none, audio: :none, input: :none, romfile: ROM, frames: 1)
    disposed = false
    nes.define_singleton_method(:step) { raise 'step failed' }
    nes.define_singleton_method(:dispose) { disposed = true }
    assert_equal 'step failed', assert_raises(RuntimeError) { nes.run }.message
    assert disposed
  end
end
