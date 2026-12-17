# frozen_string_literal: true

require 'English'
require 'open3'
require 'pty'
require 'tempfile'
require_relative 'test_helper'
require_relative '../lib/optcarrot/native'
require 'optcarrot/driver/misc'

class ExtensionTest < OptcarrotTest
  def with_drivers(audio_spec: nil, &)
    drivers = nil
    trace = TracePoint.new(:return) do |event|
      next unless event.self.equal?(Optcarrot::Driver) && event.method_id == :load

      drivers = event.return_value
      drivers[1].define_singleton_method(:spec) { audio_spec } if audio_spec
    end
    result = trace.enable(&)
    [result, *drivers]
  end

  def test_native_run
    assert_same UPSTREAM, Optcarrot::NES
    original = Optcarrot::NES.new(['--headless', '--frames', '1', ROM])
    original.run
    assert_equal 1, original.instance_variable_get(:@frame)
    assert_equal [:run], Optcarrot::Native.public_instance_methods(false)
    assert_equal %i[config_new nes_new nes_run], Optcarrot::Native.singleton_methods(false).sort
    assert_raises(TypeError) { Optcarrot::Native.nes_run(Object.new) }
    assert_raises(TypeError) { Optcarrot::Native.nes_new(Object.new) }
    nes = Optcarrot::Native.new(['--headless', '--frames', '3', '--print-fps-history', ROM])
    GC.compact if GC.respond_to?(:compact)
    output, = capture_io { nes.run }
    assert_raises(RuntimeError) { nes.run }
    assert_match(/^frame,fps-history\n0,0\n1,[\d.]+\n2,[\d.]+$/, output)
  end

  def test_headless_frames
    nes = Optcarrot::Native.new(['--headless', '--frames', FRAMES.to_s, ROM])
    calls = []
    trace = TracePoint.new(:call) { |event| calls << [event.defined_class, event.method_id] }
    trace.enable { Optcarrot::Native.nes_run(nes.instance_variable_get(:@native_nes)) }
    assert_empty(calls.reject { |_, name| %i[dispose info report].include?(name) })
  end

  def test_native_constructor_and_run_are_independent
    conf = Optcarrot::Config.new(['--headless', '--frames', '3', ROM])
    conf.define_singleton_method(:frames) { 2 }
    native_conf = Optcarrot::Native.config_new(conf)
    handle, video, _, input = with_drivers { Optcarrot::Native.nes_new(native_conf) }
    assert_same conf, video.instance_variable_get(:@conf)
    assert_raises(RuntimeError) { Optcarrot::Native.nes_new(native_conf) }
    frames = []
    test = self
    input.define_singleton_method(:tick) do |frame, _pads|
      GC.compact if GC.respond_to?(:compact)
      test.assert_raises(RuntimeError) { Optcarrot::Native.nes_run(handle) }
      frames << frame
    end
    assert_nil Optcarrot::Native.nes_run(handle)
    assert_equal [0, 1], frames
  end

  def test_invalid_bank_selection
    Tempfile.create(['invalid_bank', '.nes']) do |file|
      [2, 3].each do |id|
        header = "NES\x1a".b + [1, 1, id << 4].pack('CCC')
        prg = [0xa9, 7, 0x8d, 0, 0x80].pack('C*').ljust(16_384, "\0")
        prg[0x3ffc, 2] = [0x8000].pack('v')
        File.binwrite(file.path, header.ljust(16, "\0") + prg + ("\0" * 8192))
        nes, _, audio = with_drivers { Optcarrot::Native.new(['--headless', '--frames', '1', file.path]) }
        events = []
        audio.define_singleton_method(:dispose) { events << :audio }
        assert_raises(RuntimeError) { nes.run }
        assert_equal [:audio], events
      end
    end
  end

  def test_unsupported_mapper
    Tempfile.create(['mapper5', '.nes']) do |file|
      image = File.binread(ROM)
      image.setbyte(6, 5 << 4)
      File.binwrite(file.path, image)
      assert_raises(NotImplementedError) { Optcarrot::Native.new(['--headless', file.path]) }
    end
  end

  def test_unsupported_options
    [
      %w[--load-cpu cpu.rb], %w[--load-ppu ppu.rb],
      %w[--audio-sample-rate 11049], %w[--audio-sample-rate 4294967296], %w[--audio-bit-depth 24], %w[--frames 4294967296]
    ].each do |options|
      conf = Optcarrot::Config.new(['--headless', *options, 'missing.nes'])
      error = assert_raises(NotImplementedError) { Optcarrot::Native.config_new(conf) }
      assert_includes error.message, options.first.delete_prefix('--')
    end
  end

  def capture_frames(klass, path, frames, *options)
    nes, video, audio = with_drivers { klass.new(['--headless', '--frames', frames.to_s, *options, path]) }
    pixels = []
    sound = []
    video.define_singleton_method(:tick) do |frame|
      pixels << frame.pack('S*')
      60
    end
    audio.define_singleton_method(:tick) { |samples| sound << samples.dup }
    nes.run
    [pixels, sound]
  end

  def test_audio_formats
    [[11_050, 8], [48_000, 16], [96_000, 8]].each do |rate, bits|
      options = ['--audio-sample-rate', rate.to_s, '--audio-bit-depth', bits.to_s]
      expected_video, expected_audio = capture_frames(UPSTREAM, ROM, 45, *options)
      video, audio = capture_frames(Optcarrot::Native, ROM, 45, *options)
      assert_equal 45, audio.size
      assert(audio.any? { |samples| samples.any?(&:nonzero?) })
      audio.each_with_index do |samples, i|
        assert_equal rate / 60, samples.size
        assert_equal expected_audio[i], samples, "#{rate} Hz, #{bits} bits, frame #{i}"
        assert expected_video[i] == video[i], "video mismatch at frame #{i}"
      end
    end
  end

  def test_audio_driver_selects_format
    build = -> { Optcarrot::Native.new(['--headless', '--frames', '2', ROM]) }
    nes, _, audio = with_drivers(audio_spec: [48_000, 8], &build)
    sizes = []
    audio.define_singleton_method(:tick) { |samples| sizes << samples.size }
    nes.run
    assert_equal [800, 800], sizes
    assert_raises(NotImplementedError) { with_drivers(audio_spec: [-1, 16], &build) }
    assert_raises(NotImplementedError) { with_drivers(audio_spec: [48_000, 24], &build) }
  end

  def test_sprite_limit
    with_sprite_rom do |path|
      frames = [[], ['--sprite-limit']].map do |options|
        expected = capture_frames(UPSTREAM, path, 5, *options).first
        actual = capture_frames(Optcarrot::Native, path, 5, *options).first
        assert expected == actual, "sprite mismatch for #{options.inspect}"
        actual.last
      end
      refute frames.first == frames.last
    end
  end

  def test_custom_drivers_and_audio_failure
    events = []
    nes, video, audio, input = with_drivers { Optcarrot::Native.new(['--headless', '--frames', '2', ROM]) }
    input.define_singleton_method(:tick) do |frame, pads|
      events << frame << pads.keydown(0, 1) << pads.keyup(0, 1)
    end
    video.define_singleton_method(:tick) do |pixels|
      events << pixels.size
      60
    end
    audio.define_singleton_method(:tick) do |samples|
      events << samples.size
      raise 'audio failed'
    end
    [video, audio, input].each { |driver| driver.define_singleton_method(:dispose) { events << driver } }
    assert_equal 'audio failed', assert_raises(RuntimeError) { nes.run }.message
    assert_equal [0, 2, 0, 61_440, 735, video, audio, input], events
    error = assert_raises(RuntimeError) do
      Optcarrot::Native.nes_run(nes.instance_variable_get(:@native_nes))
    end
    assert_equal 'NES already started', error.message
  end

  def test_gui_driver_can_modify_its_copy_of_the_frame
    nes, video = with_drivers { Optcarrot::Native.new(['--headless', '--frames', '2', ROM]) }
    sizes = []
    video.define_singleton_method(:tick) do |pixels|
      Optcarrot::Driver.cutoff_overscan(pixels)
      Optcarrot::Driver.show_fps(pixels, 60, palette)
      sizes << pixels.size
      60
    end
    nes.run
    assert_equal [256 * 224, 256 * 224], sizes
  end

  def test_handle_keeps_ruby_drivers_alive
    handle = Optcarrot::Native.new(['--headless', '--frames', '2', ROM]).instance_variable_get(:@native_nes)
    GC.start
    GC.compact if GC.respond_to?(:compact)
    assert_nil Optcarrot::Native.nes_run(handle)
  end

  def test_dispose_continues_after_a_driver_error
    nes, video, audio, input = with_drivers { Optcarrot::Native.new(['--headless', '--frames', '1', ROM]) }
    events = []
    video.define_singleton_method(:dispose) { raise 'video dispose failed' }
    audio.define_singleton_method(:dispose) { events << :audio }
    input.define_singleton_method(:dispose) { events << :input }
    assert_equal 'video dispose failed', assert_raises(RuntimeError) { nes.run }.message
    assert_equal %i[audio input], events
  end

  def test_cli_terminal_input
    PTY.open do |_master, terminal|
      args = [RbConfig.ruby, OptcarrotExample::NATIVE, '--headless', '--input=term', '--frames', '3', '--print-fps', ROM]
      output = IO.popen(args, in: terminal, &:read)
      assert_predicate $CHILD_STATUS, :success?
      assert_match(/^fps: \d+/, output)
    end
  end

  def test_cli_sdl2
    env = { 'SDL_VIDEODRIVER' => 'dummy', 'SDL_AUDIODRIVER' => 'dummy', 'SDL_RENDER_DRIVER' => 'software' }
    output, status = Open3.capture2e(env, RbConfig.ruby, OptcarrotExample::NATIVE, '--sdl2', '--frames', '3', '--print-fps', ROM)
    skip 'SDL2 is not installed' if output.include?("Could not open library 'SDL2'")

    assert_predicate status, :success?, output
    assert_match(/^fps: \d+/, output)
  end

  def test_cli_benchmark
    output, status = Open3.capture2(RbConfig.ruby, OptcarrotExample::NATIVE, '--benchmark', '--frames', FRAMES.to_s, ROM)
    assert_predicate status, :success?
    assert_match(/^fps: \d+/, output)
    assert_match(/^checksum: \d+$/, output)
    assert_includes output.lines, "checksum: 59662\n" if FRAMES == 180
  end
end
