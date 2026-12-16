# frozen_string_literal: true

require 'digest/sha2'
require 'open3'
require 'tempfile'
require_relative 'test_helper'
require_relative '../lib/optcarrot_kikyo'

class ExtensionTest < OptcarrotTest
  def snapshot(nes)
    cpu = nes.cpu
    clocks = if cpu.is_a?(Optcarrot::CPU)
               [cpu.instance_variable_get(:@clk_total), cpu.instance_variable_get(:@_pc)]
             else
               [cpu.total_clock, cpu.pc]
             end
    [*clocks, cpu.current_clock, cpu.next_frame_clock, cpu.ram.pack('C*'),
     Digest::SHA256.hexdigest(nes.ppu.output_pixels.pack('L*')),
     Digest::SHA256.hexdigest(nes.apu.output.pack('l*'))]
  end

  def test_driver_input_reaches_the_cpu_on_the_next_frame
    Tempfile.create(['controllers', '.nes']) do |file|
      # Keep strobe high and sample both A buttons into RAM at $10 and $11.
      program = [0xa9, 1, 0x8d, 0x16, 0x40, 0xad, 0x16, 0x40, 0x85, 0x10, 0xad, 0x17, 0x40, 0x85, 0x11, 0x4c, 5, 0x80]
      prg = program.pack('C*').ljust(16_384, "\0")
      prg[0x3ffc, 2] = [0x8000].pack('v')
      File.binwrite(file.path, "NES\x1a\x01".ljust(16, "\0") + prg)
      nes = Optcarrot::NES.new(['--headless', file.path])
      nes.input.define_singleton_method(:tick) do |frame, pads|
        pads.keyup(0, Optcarrot::Pad::A)
        pads.keydown(frame % 2, Optcarrot::Pad::A)
      end
      [[64, 64], [65, 64], [64, 65]].each do |expected|
        nes.step
        assert_equal expected, nes.cpu.ram[16, 2]
      end
    ensure
      nes&.dispose
    end
  end

  def test_reset_during_driver_callback_keeps_live_views
    nes = Optcarrot::NES.new(['--headless', ROM])
    cpu = nes.cpu
    nes.input.define_singleton_method(:tick) { |*, **| nes.reset }
    assert_equal 'Cannot reset during a frame', assert_raises(RuntimeError) { nes.step }.message
    assert_same cpu, nes.cpu
    nes.reset
    assert_same cpu, nes.cpu
    nes = nil
    GC.start
    GC.compact if GC.respond_to?(:compact)
    assert_equal 2048, cpu.ram.size
  end

  def test_native_run_state
    nes = Optcarrot::NES.new(['--headless', '--frames', '3', '--print-fps-history', ROM])
    %i[initialize reset step].each { assert_nil Optcarrot::NES.instance_method(it).source_location }
    assert_nil nes.cpu.method(:current_clock).source_location
    assert_nil nes.ppu.method(:output_pixels).source_location
    assert_nil nes.apu.method(:output).source_location
    assert_nil nes.pads.method(:keydown).source_location
    assert_instance_of Optcarrot::Native::NES, nes
    assert_equal 3, nes.frame_target
    assert_equal nes.frame_target, nes.instance_variable_get(:@frame_target)
    assert_predicate nes, :save_fps_history?
    history = nes.instance_variable_get(:@fps_history)
    pads = nil
    nes.input.define_singleton_method(:tick) { |_frame, controllers| pads = controllers }
    nes.step
    assert_equal 1, nes.frame
    assert_equal 1, history.size
    assert_same history, nes.fps_history
    assert_equal 2, pads.keydown(0, 1)
    assert_equal 130, pads.keydown(0, 7)
    assert_equal 128, pads.keyup(0, 1)
    assert_equal 1, pads.keydown(1, 0)
    assert_raises(IndexError) { pads.keydown(-1, 0) }
    assert_raises(IndexError) { pads.keyup(2, 0) }
    assert_raises(RangeError) { pads.keydown(0, 8) }
    assert_raises(RangeError) { pads.keyup(0, -1) }

    views = [nes.cpu, nes.ppu, nes.apu, pads]
    nes.reset
    assert_equal 1, nes.frame
    assert_equal 3, nes.frame_target
    assert_same history, nes.instance_variable_get(:@fps_history)
    assert_equal 0, pads.keyup(0, 0)
    assert_equal 0, pads.keyup(1, 0)
    nes.step
    views.zip([nes.cpu, nes.ppu, nes.apu, pads]) { |before, after| assert_same before, after }
    assert_equal 2, history.size
    assert_equal 2, nes.instance_variable_get(:@frame)
    capture_io { nes.run }
    assert_equal 3, nes.frame
    assert_equal 3, history.size
  end

  def test_headless_frames
    assert_predicate FRAMES, :positive?
    upstream = UPSTREAM.new(['--headless', ROM])
    upstream.reset
    assert_nil Optcarrot::NES.instance_method(:step).source_location
    a, b = Array.new(2) { Optcarrot::NES.new(['--headless', ROM]) }
    assert_instance_of Optcarrot::Native::CPU, a.cpu
    assert_nil a.instance_variable_get(:@frame_target)
    assert_nil a.instance_variable_get(:@fps_history)
    calls = []
    trace = TracePoint.new(:call) { |event| calls << [event.defined_class, event.method_id] }
    first = nil
    FRAMES.times do |i|
      upstream.step
      frame = snapshot(upstream)
      first ||= frame
      trace.enable { a.step }
      assert_equal frame, snapshot(a), "frame #{i}"
      next unless i.zero?

      b.step
      assert_equal frame, snapshot(b)
      GC.compact if GC.respond_to?(:compact)
    end
    assert_empty calls.uniq, 'Ruby methods called during native frames'
    assert_equal first, snapshot(b)
    cpu = a.cpu
    a.reset
    assert_same cpu, a.cpu
    a.step
    assert_equal first, snapshot(a)
    assert_predicate cpu.ram, :frozen?
    assert_predicate a.ppu.output_pixels, :frozen?
    assert_predicate a.apu.output, :frozen?
  ensure
    upstream&.dispose
    a&.dispose
    b&.dispose
  end

  def test_bank_switching
    [[4, 8, 4, Optcarrot::Native::MMC3], [1, 8, 4, Optcarrot::Native::MMC1], [2, 8, 0, Optcarrot::Native::UxROM],
     [3, 2, 4, Optcarrot::Native::CNROM]].each do |id, prg, chr, klass|
      Tempfile.create(['mapper', '.nes']) do |file|
        header = "NES\x1a".b + [prg, chr, id << 4].pack('CCC')
        data = Random.new(id).bytes((prg * 16_384) + (chr * 8192))
        File.binwrite(file.path, header.ljust(16, "\0") + data)
        upstream = UPSTREAM.new(['--headless', file.path])
        upstream.reset
        nes = Optcarrot::NES.new(['--headless', file.path])
        assert_instance_of klass, nes.rom
        NativeNES.open(file.path) do |native|
          [0, 1, 2, 3, 4, 5, 6, 7, 255].each do |bank|
            writes = if id == 4
                       [[0x8000, 6 | (bank[0] << 6)], [0x8001, bank], [0x8000, 2 | (bank[1] << 7)],
                        [0x8001, bank], [0xa000, bank & 1]]
                     elsif id == 1
                       [[0x8000, 0x1c | (bank & 3)], [0xa000, bank & 7], [0xc000, 6], [0xe000, bank & 7]].flat_map do |addr, value|
                         Array.new(5) { |bit| [addr, value[bit]] }
                       end
                     else
                       [[0x8000, bank]]
                     end
            upstream.reset
            writes.each { |addr, value| upstream.cpu.store(addr, value) }
            expected = (0x8000..0xffff).map { upstream.cpu.fetch(it) }.pack('C*')
            ppu = upstream.ppu
            refs = ppu.instance_variable_get(:@nmt_ref).map { it.equal?(ppu.instance_variable_get(:@nmt_mem)[1]) ? 1 : 0 }
            assert_equal [refs, expected, ppu.instance_variable_get(:@chr_mem).pack('C*')], native.bank_mapping(writes)
          end
        end
      ensure
        nes&.dispose
        upstream&.dispose
      end
    end
  end

  def test_mmc3_a12_interrupt
    Tempfile.create(['mmc3', '.nes']) do |file|
      # Enable IRQs and signal two rising edges through PPUADDR.
      code = [0x58, 0xa9, 1, 0x8d, 0, 0xc0, 0x8d, 1, 0xc0, 0x8d, 1, 0xe0]
      [0x10, 0, 0x10].each { |hi| code.push(0xa9, hi, 0x8d, 6, 0x20, 0xa9, 0, 0x8d, 6, 0x20) }
      code.push(0x4c, code.size, 0xe0)
      prg = ("\xea".b * 32_768)
      prg[0x6000, code.size] = code.pack('C*')
      # Record the interrupt and acknowledge it at $e000.
      prg[0x6100, 8] = [0xa9, 0x42, 0x85, 0x11, 0x8d, 0, 0xe0, 0x40].pack('C*')
      prg[-4, 4] = [0xe000, 0xe100].pack('v2')
      File.binwrite(file.path, "NES\x1a\x02\x00\x40".ljust(16, "\0") + prg)
      upstream = UPSTREAM.new(['--headless', file.path])
      upstream.reset
      nes = Optcarrot::NES.new(['--headless', file.path])
      3.times do
        upstream.step
        nes.step
        assert_equal 0x42, upstream.cpu.ram[0x11]
        assert_equal snapshot(upstream), snapshot(nes)
      end
    ensure
      nes&.dispose
      upstream&.dispose
    end
  end

  def test_invalid_bank_selection
    Tempfile.create(['invalid_bank', '.nes']) do |file|
      [2, 3].each do |id|
        header = "NES\x1a".b + [1, 1, id << 4].pack('CCC')
        prg = [0xa9, 7, 0x8d, 0, 0x80].pack('C*').ljust(16_384, "\0")
        prg[0x3ffc, 2] = [0x8000].pack('v')
        File.binwrite(file.path, header.ljust(16, "\0") + prg + ("\0" * 8192))
        nes = Optcarrot::NES.new(['--headless', file.path])
        assert_raises(RuntimeError) { nes.step }
        nes.reset
        nes.dispose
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
    drivers = Optcarrot::NES.new(['--headless', '--print-p95fps', ROM])
    drivers.input.define_singleton_method(:tick) do |frame, pads|
      events << frame
      pads.keydown(0, 1)
    end
    drivers.video.define_singleton_method(:tick) do |pixels|
      events << pixels.size
      60
    end
    drivers.audio.define_singleton_method(:tick) { |samples| events << samples.size }
    drivers.step
    assert_equal [0, 61_440, 735], events
    assert_equal 60, drivers.fps
    assert_equal [60], drivers.instance_variable_get(:@fps_history)
    fail_once = true
    drivers.audio.define_singleton_method(:tick) do |_samples|
      next unless fail_once

      fail_once = false
      raise 'audio failed'
    end
    assert_equal 'audio failed', assert_raises(RuntimeError) { drivers.step }.message
    assert_equal [60, 60], drivers.instance_variable_get(:@fps_history)
    assert_equal 1, drivers.instance_variable_get(:@frame)
    drivers.reset
    drivers.step
    assert_equal [1, 61_440, 1, 61_440], events.last(4)
    assert_equal [60, 60, 60], drivers.instance_variable_get(:@fps_history)
    assert_equal 2, drivers.instance_variable_get(:@frame)
    capture_io { drivers.dispose }
  end

  def test_cli_benchmark
    output, status = Open3.capture2(RbConfig.ruby, '-Ilib', '-r', OptcarrotExample::WRAPPER,
                                    'bin/optcarrot', '--benchmark', '--frames', FRAMES.to_s, ROM, chdir: OptcarrotExample::UPSTREAM)
    assert_predicate status, :success?
    assert_match(/^fps: \d+/, output)
    assert_match(/^checksum: \d+$/, output)
    assert_includes output.lines, "checksum: 59662\n" if FRAMES == 180
  end

  def test_run_disposes_after_failure
    nes = Optcarrot::NES.new(video: :none, audio: :none, input: :none, romfile: ROM, frames: 1)
    disposed = false
    nes.define_singleton_method(:step) { raise 'step failed' }
    nes.define_singleton_method(:dispose) { disposed = true }
    assert_equal 'step failed', assert_raises(RuntimeError) { nes.run }.message
    assert disposed
  end
end
