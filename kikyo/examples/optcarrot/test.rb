# frozen_string_literal: true

require 'digest/sha2'
require 'minitest/autorun'
require 'open3'
require 'tempfile'
require 'optcarrot'
require_relative 'tools/core_probe'

class OptcarrotTest < Minitest::Test
  UPSTREAM = Optcarrot::NES.dup
  ROOT = File.expand_path('../../../build/optcarrot-upstream', __dir__)
  ROM = File.join(ROOT, 'examples/Lan_Master.nes')
  FRAMES = Integer(ENV.fetch('FRAMES', '180'))

  def compare_cpu(nes, label, dma: false)
    @probe.run(nes, dma:) { |expected, actual| assert_equal expected, actual, label }
  end

  def instructions
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    cpu = nes.cpu
    # Stop the clock loop after a single instruction. Addressing modes use
    # mirrored RAM, including page crossings and zero-page wraparound.
    [0, 255].each do |seed|
      256.times do |opcode|
        cpu.ram.fill(2)
        cpu.ram[0x200, 3] = [opcode, 0x81, 2]
        state = [0x200, seed, seed, seed, seed, seed & 1, seed & 0x80, 0xfd, 4, 0,
                 0, 0, 0, 0, 0xffffffff, 0xffffffff, 0, false, 0]
        CoreProbe::CPU.zip(state) { |name, value| cpu.instance_variable_set("@#{name}", value) }
        cpu.next_frame_clock = 1
        compare_cpu(nes, format('opcode %02x, seed %d', opcode, seed))
      end
    end
  ensure
    nes&.dispose
  end

  def sprite_dma(offset = 0)
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    nes.ppu.setup_frame
    nes.ppu.instance_variable_set(:@regs_oam, offset)
    cpu = nes.cpu
    # Exercise direct zero-page writes as well as mapped stores before DMA.
    code = [0x8d, 0x20, 0x02, 0xa9, 0x02]
    cpu.ram[0, code.size + 5] = [0xa9, 0x75, *code, 0x8d, 0x14, 0x40]
    cpu.instance_variable_set(:@_pc, 0)
    cpu.instance_variable_set(:@clk, 0)
    cpu.next_frame_clock = 11 * Optcarrot::CPU::CLK_1
    compare_cpu(nes, 'sprite DMA', dma: true)
    assert_equal 0x75, nes.ppu.instance_variable_get(:@sp_ram)[(offset + 0x20) % 256]
  ensure
    nes&.dispose
  end

  def controller_reads
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    pads = nes.instance_variable_get(:@pads).instance_variable_get(:@pads)
    pads[0].buttons = 0x59
    pads[1].buttons = 0xb6
    cpu = nes.cpu
    # Read once with the strobe high, then shift past the eight button bits.
    code = [0xa9, 1, 0x8d, 0x16, 0x40, 0xad, 0x16, 0x40, 0x85, 0xef, 0xa9, 0, 0x8d, 0x16, 0x40]
    20.times { |i| code.push(0xad, 0x16 + (i % 2), 0x40, 0x85, 0xc0 + i) }
    cpu.ram[0, code.size + 3] = code + [0x4c, code.size, 0]
    cpu.instance_variable_set(:@_pc, 0)
    cpu.instance_variable_set(:@clk, 0)
    cpu.next_frame_clock = 180 * Optcarrot::CPU::CLK_1
    compare_cpu(nes, __method__.to_s)
  ensure
    nes&.dispose
  end

  def mirrored_read
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    banks = nes.ppu.instance_variable_get(:@nmt_ref)
    mirror = (1..3).find { |i| banks[i].equal?(banks.first) }
    refute_nil mirror
    # Write the first bank, then read through its mirror in the same CPU run.
    writes = [[6, 0x20], [6, 0], [7, 0x56], [6, 0x20 + (mirror << 2)], [6, 0]]
    code = writes.flat_map { |port, data| [0xa9, data, 0x8d, port, 0x20] }
    code.concat([0xad, 7, 0x20] * 2) # PPUDATA buffers the first read.
    cpu = nes.cpu
    cpu.ram[0, code.size] = code
    cpu.instance_variable_set(:@_pc, 0)
    cpu.instance_variable_set(:@clk, 0)
    cpu.next_frame_clock = ((writes.size * 6) + 8) * Optcarrot::CPU::CLK_1
    compare_cpu(nes, __method__.to_s)
    [cpu.instance_variable_get(:@_a), banks.first[0]]
  ensure
    nes&.dispose
  end

  def oscillator_clocks
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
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
    compare_cpu(nes, __method__.to_s)
    assert_same Optcarrot::APU::OSCILLATOR_CLOCKS[1], nes.apu.instance_variable_get(:@oscillator_clocks)
    assert_same Optcarrot::APU::Pulse::WAVE_FORM[0], nes.apu.instance_variable_get('@pulse_0').instance_variable_get(:@form)
    assert_same Optcarrot::APU::Noise::NEXT_BITS_6, nes.apu.instance_variable_get(:@noise).instance_variable_get(:@shifter)
    cpu.instance_variable_get(:@_a)
  ensure
    nes&.dispose
  end

  def dmc_dma(control)
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    cpu = nes.cpu
    # Program the fastest DMC period, a one-byte sample and a midrange DAC.
    code = [control, 63, 0, 0, 16].zip([0x10, 0x11, 0x12, 0x13, 0x15]).flat_map do |data, port|
      [0xa9, data, 0x8d, port, 0x40]
    end
    cpu.ram[0, code.size + 3] = code + [0x4c, code.size, 0]
    cpu.instance_variable_set(:@_pc, 0)
    cpu.instance_variable_set(:@clk, 0)
    cpu.next_frame_clock = 2500 * Optcarrot::CPU::CLK_1
    compare_cpu(nes, __method__.to_s)
  ensure
    nes&.dispose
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

  def test_core
    CoreProbe.open(ROM) do |probe|
      @probe = probe
      instructions
      controller_reads
      [0x0f, 0x4f, 0x8f].each { dmc_dma(it) }
      sprite_dma
      sprite_dma(7)
      assert_equal [0x56, 0x56], mirrored_read
      assert_equal 15, oscillator_clocks
      assert_equal channel_samples, probe.samples
    end
  end

  # Run the generated Ruby dispatchers against spies before compiling them.
  # Compare targets, including channel identity, without touching device state.
  def test_bus_mapping
    nes = UPSTREAM.new(['--headless', ROM])
    cpu = nes.cpu
    nes.reset
    # Upstream's caches retain first registration order, even for the
    # temporary handlers replaced by the cartridge.
    maps = { fetch: cpu.instance_variable_get(:@peeks).keys,
             store: cpu.instance_variable_get(:@pokes).keys.compact + [Optcarrot::CPU.method(:poke_nop)] }
    reads = cpu.instance_variable_get(:@fetch)
    writes = cpu.instance_variable_get(:@store)
    targets = Hash.new { |h, device| h[device] = Object.new }.compare_by_identity
    observed = nil
    maps.values.flatten(1).grep(Method).uniq.each do |handler|
      next if handler.receiver.equal?(cpu.ram) || handler.name == :poke_nop

      targets[handler.receiver].define_singleton_method(handler.name) { |*args| observed = [handler, args] }
    end
    memory = (0...2048).map { cpu.fetch(it) } + (32_768...65_536).map { cpu.fetch(it) }
    2048.times { |i| cpu.store(i, (i * 31) & 255) }
    memory.concat(Array.new(8192) { cpu.fetch(it) })
    assert_equal memory.pack('C*'), CoreProbe.open(ROM, &:memory)
    tags = CoreProbe.open(ROM) do |probe|
      assert_equal %i[@peeks @pokes].map { cpu.instance_variable_get(it).size }, probe.bus_cache_sizes
      probe.bus_tags
    end
    native = Optcarrot::CPU.allocate
    %i[fetch store].each do |field|
      variants = {}
      handlers = maps.fetch(field).to_h do |handler|
        if handler.is_a?(Array) || handler.receiver.equal?(cpu.ram)
          tag = variants[handler.is_a?(Array) ? handler.size : :writer] ||= variants.size + 1
          next [tag, ->(*args) { observed = [handler, args] }]
        end
        receiver = handler.receiver
        key = [receiver.is_a?(Module) ? receiver : receiver.class, handler.name]
        tag = variants[key] ||= variants.size + 1
        tag |= 0x10000 if receiver.equal?(nes.apu.instance_variable_get('@pulse_1'))
        [tag, receiver.is_a?(Module) ? handler : targets[receiver].method(handler.name)]
      end
      table = tags.fetch(field).map { |tag| handlers.fetch(tag) }
      native.instance_variable_set("@#{field}", table)
    end

    unused = Optcarrot::CPU.method(:poke_nop)
    mismatch = 0x10000.times.find do |addr|
      observed = nil
      native.fetch(addr)
      next true unless observed == [reads[addr], [addr]]

      observed = nil
      native.store(addr, 42)
      write = writes[addr]
      expected = write == unused ? nil : [write, [addr, 42]]
      observed != expected
    end
    assert_nil mismatch, "first CPU bus mismatch at #{mismatch}"
    # The second byte of a word at the top of the bus falls outside the map.
    observed = nil
    native.fetch(0x10000)
    assert_equal [cpu.method(:peek_nop), [0x10000]], observed
    observed = nil
    native.store(0x10000, 42)
    assert_nil observed
  ensure
    nes&.dispose
  end

  def test_background_lookups
    random = Random.new(123)
    tiles = {}.compare_by_identity
    Optcarrot::PPU::TILE_LUT.each_with_index { |row, i| tiles[row] = i }
    CoreProbe.open(ROM) do |probe|
      %i[horizontal vertical].each do |mode|
        4.times do |page|
          banks = Array.new(2) { Array.new(1024, 0xff) }
          refs = banks.values_at(*Optcarrot::PPU::NMT_TABLE.fetch(mode))
          bytes = Array.new(1024) { random.rand(256) }
          refs[page].replace(bytes)
          renderer = Optcarrot::PPU.allocate
          renderer.instance_variable_set(:@nmt_ref, refs)
          renderer.send(:setup_lut)
          names, attrs = probe.background(mode, page, bytes)
          expected = renderer.instance_variable_get(:@attr_lut).flat_map do |address, row, shift|
            [address, tiles.fetch(row), shift]
          end
          assert names == renderer.instance_variable_get(:@name_lut).pack('S*'), "names for #{mode} page #{page}"
          assert attrs == expected.pack('S*'), "attributes for #{mode} page #{page}"
        end
      end
    end
  end

  def test_driver_input_reaches_the_cpu_on_the_next_frame
    require_relative 'lib/optcarrot_kikyo'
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
    require_relative 'lib/optcarrot_kikyo'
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
    require_relative 'lib/optcarrot_kikyo'
    nes = Optcarrot::NES.new(['--headless', '--frames', '3', '--print-fps-history', ROM])
    %i[initialize reset step].each { assert_nil Optcarrot::NES.instance_method(it).source_location }
    assert_nil nes.cpu.method(:current_clock).source_location
    assert_nil nes.ppu.method(:output_pixels).source_location
    assert_nil nes.apu.method(:output).source_location
    assert_nil nes.pads.method(:keydown).source_location
    machine = nes.instance_variable_get(:@machine)
    assert_equal 3, machine.frame_target
    assert_equal machine.frame_target, nes.instance_variable_get(:@frame_target)
    assert_predicate machine, :save_fps_history?
    history = nes.instance_variable_get(:@fps_history)
    pads = nil
    nes.input.define_singleton_method(:tick) { |_frame, controllers| pads = controllers }
    nes.step
    assert_equal 1, machine.frame
    assert_equal 1, history.size
    assert_same history, machine.fps_history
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
    assert_equal 1, machine.frame
    assert_equal 3, machine.frame_target
    assert_same history, nes.instance_variable_get(:@fps_history)
    assert_equal 0, pads.keyup(0, 0)
    assert_equal 0, pads.keyup(1, 0)
    nes.step
    views.zip([nes.cpu, nes.ppu, nes.apu, pads]) { |before, after| assert_same before, after }
    assert_equal 2, history.size
    assert_equal 2, nes.instance_variable_get(:@frame)
    capture_io { nes.run }
    assert_equal 3, machine.frame
    assert_equal 3, history.size
  end

  def test_frames_and_entry_point
    assert_predicate FRAMES, :positive?
    upstream = UPSTREAM.new(['--headless', ROM])
    upstream.reset
    reference = []
    CoreProbe.open(ROM) do |probe|
      probe.frame(upstream, reset: true) { |expected, actual| assert_equal expected, actual, 'device state after reset' }
      FRAMES.times do |i|
        upstream.step
        probe.frame(upstream) { |expected, actual| assert_equal expected, actual, "device state at frame #{i}" }
        reference << snapshot(upstream)
      end
    end
    upstream.dispose
    require_relative 'lib/optcarrot_kikyo'
    assert_nil Optcarrot::NES.instance_method(:step).source_location
    a, b = Array.new(2) { Optcarrot::NES.new(['--headless', ROM]) }
    assert_instance_of Optcarrot::Native::CPU, a.cpu
    assert_nil a.instance_variable_get(:@frame_target)
    assert_nil a.instance_variable_get(:@fps_history)
    calls = []
    trace = TracePoint.new(:call) { |event| calls << [event.defined_class, event.method_id] }
    reference.each_with_index do |frame, i|
      trace.enable { a.step }
      assert_equal frame, snapshot(a), "frame #{i}"
      next unless i.zero?

      b.step
      assert_equal frame, snapshot(b)
      GC.compact if GC.respond_to?(:compact)
    end
    assert_empty calls.uniq, 'Ruby methods called during native frames'
    assert_equal reference.first, snapshot(b)
    cpu = a.cpu
    a.reset
    assert_same cpu, a.cpu
    a.step
    assert_equal reference.first, snapshot(a)
    assert_predicate cpu.ram, :frozen?
    assert_predicate a.ppu.output_pixels, :frozen?
    assert_predicate a.apu.output, :frozen?
    a.dispose
    b.dispose

    fallback = Optcarrot::NES.new(['--headless', '--sprite-limit', ROM])
    assert_instance_of Optcarrot::CPU, fallback.cpu
    fallback.reset
    fallback.step
    fallback.dispose

    Tempfile.create(['mapper', '.nes']) do |file|
      image = File.binread(ROM)
      image.setbyte(6, 0x21) # Mapper 2, vertical mirroring.
      File.binwrite(file.path, image)
      mapped = Optcarrot::NES.new(['--headless', file.path])
      assert_instance_of Optcarrot::UxROM, mapped.instance_variable_get(:@rom)
      mapped.reset
      mapped.step
      assert_equal reference.first, snapshot(mapped)
      mapped.dispose
    end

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
    assert_equal 1, drivers.instance_variable_get(:@frame)
    drivers.reset
    drivers.step
    assert_equal [1, 61_440, 1, 61_440], events.last(4)
    assert_equal 2, drivers.instance_variable_get(:@frame)
    capture_io { drivers.dispose }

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
