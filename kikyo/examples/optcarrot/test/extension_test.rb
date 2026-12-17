# frozen_string_literal: true

require 'open3'
require 'tempfile'
require_relative 'test_helper'
require_relative '../lib/optcarrot_kikyo'

class ExtensionTest < OptcarrotTest
  def test_native_run
    assert_same Object, Optcarrot::NES.superclass
    assert_equal [:run], Optcarrot::NES.public_instance_methods(false)
    assert_equal UPSTREAM::FPS, Optcarrot::NES::FPS
    assert_empty Optcarrot::Native.constants(false)
    assert_equal %i[nes_new nes_run], Optcarrot::Native.singleton_methods(false).sort
    assert_raises(TypeError) { Optcarrot::Native.nes_run(Object.new, nil) }
    nes = Optcarrot::NES.new(['--headless', '--frames', '3', '--print-fps-history', ROM])
    GC.compact if GC.respond_to?(:compact)
    output, = capture_io { nes.run }
    assert_raises(RuntimeError) { nes.run }
    assert_match(/^frame,fps-history\n0,0\n1,[\d.]+\n2,[\d.]+$/, output)
  end

  def test_headless_frames
    nes = Optcarrot::NES.new(['--headless', '--frames', FRAMES.to_s, ROM])
    calls = []
    trace = TracePoint.new(:call) { |event| calls << [event.defined_class, event.method_id] }
    trace.enable { Optcarrot::Native.nes_run(nes.instance_variable_get(:@nes), nes.instance_variable_get(:@drivers)) }
    assert_empty(calls.reject { |_, name| %i[dispose info].include?(name) })
  end

  def test_native_constructor_and_run_are_independent
    conf = Optcarrot::Config.new(['--headless', '--frames', '2', ROM])
    image = File.binread(ROM)
    handle = Optcarrot::Native.nes_new(conf, image)
    image.clear
    drivers = Optcarrot::NES.const_get(:Drivers).new(conf)
    frames = []
    test = self
    input = drivers.instance_variable_get(:@input)
    input.define_singleton_method(:tick) do |frame, _pads|
      GC.compact if GC.respond_to?(:compact)
      test.assert_raises(RuntimeError) { Optcarrot::Native.nes_run(handle, drivers) }
      frames << frame
    end
    assert_nil Optcarrot::Native.nes_run(handle, drivers)
    assert_equal [0, 1], frames
  end

  def test_invalid_bank_selection
    Tempfile.create(['invalid_bank', '.nes']) do |file|
      [2, 3].each do |id|
        header = "NES\x1a".b + [1, 1, id << 4].pack('CCC')
        prg = [0xa9, 7, 0x8d, 0, 0x80].pack('C*').ljust(16_384, "\0")
        prg[0x3ffc, 2] = [0x8000].pack('v')
        File.binwrite(file.path, header.ljust(16, "\0") + prg + ("\0" * 8192))
        nes = Optcarrot::NES.new(['--headless', '--frames', '1', file.path])
        events = []
        nes.instance_variable_get(:@drivers).instance_variable_get(:@audio).define_singleton_method(:dispose) { events << :audio }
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
      assert_raises(NotImplementedError) { Optcarrot::NES.new(['--headless', file.path]) }
    end
  end

  def test_unsupported_options
    assert_raises(NotImplementedError) { Optcarrot::NES.new(['--headless', '--sprite-limit', ROM]) }
  end

  def test_custom_drivers_and_audio_failure
    events = []
    nes = Optcarrot::NES.new(['--headless', '--frames', '2', ROM])
    input, video, audio = %i[@input @video @audio].map { nes.instance_variable_get(:@drivers).instance_variable_get(it) }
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
      Optcarrot::Native.nes_run(nes.instance_variable_get(:@nes), nes.instance_variable_get(:@drivers))
    end
    assert_equal 'native instance failed', error.message
  end

  def test_cli_benchmark
    output, status = Open3.capture2(RbConfig.ruby, '-Ilib', '-r', OptcarrotExample::WRAPPER,
                                    'bin/optcarrot', '--benchmark', '--frames', FRAMES.to_s, ROM, chdir: OptcarrotExample::UPSTREAM)
    assert_predicate status, :success?
    assert_match(/^fps: \d+/, output)
    assert_match(/^checksum: \d+$/, output)
    assert_includes output.lines, "checksum: 59662\n" if FRAMES == 180
  end
end
