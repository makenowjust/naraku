# frozen_string_literal: true

require 'digest/sha2'
require 'minitest/autorun'
require 'open3'
require 'optcarrot'
require_relative 'tools/background'
require_relative 'tools/register_map'

class OptcarrotTest < Minitest::Test
  ROOT = File.expand_path('../../../build/optcarrot-upstream', __dir__)
  ROM = File.join(ROOT, 'examples/Lan_Master.nes')
  FRAMES = Integer(ENV.fetch('FRAMES', '180'))

  CPU_FIELDS = %w[@_pc @_a @_x @_y @_p_nz @_p_c @_p_v @_sp @_p_i @_p_d @opcode @addr @data @clk_target @clk_nmi @clk_irq
                  @clk @jammed @irq_flags].freeze

  def cpu_state(cpu)
    [CPU_FIELDS.map { cpu.instance_variable_get(it) }, cpu.ram.pack('C*')]
  end

  def instructions
    nes = Optcarrot::NES.new(['--headless', ROM])
    nes.reset
    cpu = nes.cpu
    # Stop the clock loop after a single instruction. Addressing modes use
    # mirrored RAM, including page crossings and zero-page wraparound.
    [0, 255].flat_map do |seed|
      Array.new(256) do |opcode|
        cpu.ram.fill(2)
        cpu.ram[0x200, 3] = [opcode, 0x81, 2]
        state = [0x200, seed, seed, seed, seed, seed & 1, seed & 0x80, 0xfd, 4, 0,
                 0, 0, 0, 0, 0xffffffff, 0xffffffff, 0, false, 0]
        CPU_FIELDS.zip(state) { |name, value| cpu.instance_variable_set(name, value) }
        cpu.next_frame_clock = 1
        cpu.run
        cpu_state(cpu)
      end
    end
  ensure
    nes&.dispose
  end

  def sprite_dma(offset = 0, trace = nil, mapper: false)
    nes = Optcarrot::NES.new(['--headless', ROM])
    if mapper
      # A ROM subclass uses the dynamic mapping path even with the same banks.
      rom = nes.instance_variable_get(:@rom)
      custom = Class.new(Optcarrot::ROM).allocate
      rom.instance_variables.each { |ivar| custom.instance_variable_set(ivar, rom.instance_variable_get(ivar)) }
      nes.instance_variable_set(:@rom, custom)
    end
    nes.reset
    nes.ppu.setup_frame
    nes.ppu.instance_variable_set(:@regs_oam, offset)
    cpu = nes.cpu
    # Exercise direct zero-page writes as well as mapped stores before DMA.
    code = mapper ? [0x85, 0x20, 0xa9, 0] : [0x8d, 0x20, 0x02, 0xa9, 0x02]
    cpu.ram[0, code.size + 5] = [0xa9, 0x75, *code, 0x8d, 0x14, 0x40]
    cpu.instance_variable_set(:@_pc, 0)
    cpu.instance_variable_set(:@clk, 0)
    cpu.next_frame_clock = 11 * Optcarrot::CPU::CLK_1
    trace ? trace.enable { cpu.run } : cpu.run
    [cpu_state(cpu), nes.ppu.instance_variable_get(:@sp_ram).dup]
  ensure
    nes&.dispose
  end

  def controller_reads(trace = nil)
    nes = Optcarrot::NES.new(['--headless', ROM])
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
    trace ? trace.enable { cpu.run } : cpu.run
    [cpu_state(cpu), pads.map { it.instance_variable_get(:@stream) }]
  ensure
    nes&.dispose
  end

  def address_edges
    nes = Optcarrot::NES.new(['--headless', ROM])
    nes.reset
    ppu = nes.ppu
    edges = []
    monitor = Object.new
    monitor.define_singleton_method(:a12_signaled) { |clk| edges << clk }
    ppu.monitor_a12_rising_edge(monitor)
    cpu = nes.cpu
    cpu.ram[0, 10] = [0xa9, 0x10, 0x8d, 6, 0x20, 0xa9, 0, 0x8d, 6, 0x20]
    cpu.instance_variable_set(:@_pc, 0)
    cpu.instance_variable_set(:@clk, 0)
    cpu.next_frame_clock = 12 * Optcarrot::CPU::CLK_1
    cpu.run
    assert_equal 1, edges.size
    ppu.setup_frame
    ppu.vsync
    ppu.instance_variable_set(:@any_show, true)
    ppu.instance_variable_set(:@bg_pattern_base, 0x1000)
    ppu.instance_variable_set('@bg_pattern_base_15', 0x8000)
    ppu.setup_frame
    ppu.vsync
    edges
  ensure
    nes&.dispose
  end

  def mirrored_read(trace = nil)
    nes = Optcarrot::NES.new(['--headless', ROM])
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
    trace ? trace.enable { cpu.run } : cpu.run
    [cpu.instance_variable_get(:@_a), banks.first[0]]
  ensure
    nes&.dispose
  end

  def oscillator_clocks(trace = nil)
    nes = Optcarrot::NES.new(['--headless', ROM])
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
    trace ? trace.enable { cpu.run } : cpu.run
    assert_same Optcarrot::APU::OSCILLATOR_CLOCKS[1], nes.apu.instance_variable_get(:@oscillator_clocks)
    assert_same Optcarrot::APU::Pulse::WAVE_FORM[0], nes.apu.instance_variable_get('@pulse_0').instance_variable_get(:@form)
    assert_same Optcarrot::APU::Noise::NEXT_BITS_6, nes.apu.instance_variable_get(:@noise).instance_variable_get(:@shifter)
    [cpu.instance_variable_get(:@_a), audio_state(nes.apu)]
  ensure
    nes&.dispose
  end

  def dmc_dma(control, trace = nil)
    nes = Optcarrot::NES.new(['--headless', ROM])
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
    trace ? trace.enable { cpu.run } : cpu.run
    [cpu_state(cpu), audio_state(nes.apu), nes.apu.instance_variable_get(:@buffer).dup]
  ensure
    nes&.dispose
  end

  def snapshot(nes, trace)
    trace ? trace.enable { nes.step } : nes.step
    registers = %w[@io_latch @io_buffer @scroll_latch @scroll_toggle @scroll_xfine @regs_oam @need_nmi @vblank @vblanking
                   @sp_addr @sp_index @sp_latch @sp_phase @sp_overflow @sp_buffered @sp_zero_in_line
                   @bg_enabled @sp_enabled @sp_active @scroll_addr_0_4 @scroll_addr_5_14 @name_io_addr @io_addr @io_pattern @bg_pattern]
    [audio_state(nes.apu), cpu_state(nes.cpu), registers.map { nes.ppu.instance_variable_get(it) },
     nes.ppu.instance_variable_get(:@sp_buffer).dup, nes.ppu.instance_variable_get(:@sp_map).map(&:dup),
     nes.ppu.instance_variable_get(:@bg_pixels).dup, Digest::SHA256.hexdigest(nes.ppu.output_pixels.pack('S<*')),
     Digest::SHA256.hexdigest(nes.apu.output.pack('s<*')), nes.cpu.current_clock]
  end

  def audio_state(apu)
    channels = %w[@pulse_0 @pulse_1 @triangle @noise @dmc @mixer]
    fields = %w[@out_dac @out_buffer @out_active @dma_address @dma_buffered @dma_length_counter @cur_sample
                @active @valid_freq @freq @wave_length @sweep_shift @sweep_increase @sweep_count @sweep_rate @sweep_reload
                @linear_counter @linear_counter_start @linear_counter_load @status
                @out_shifter @timer @step @amp @bits @lin_sample @acc @prev @next]
    counters = %i[@frame_counter @rate_counter @dmc_clock @frame_irq_clock @frame_divider @frame_irq_repeat]
    [counters.map { apu.instance_variable_get(it) }] + channels.map do |name|
      channel = apu.instance_variable_get(name)
      state = fields.map { channel.instance_variable_get(it) }
      %i[@length_counter @envelope].each do |field|
        child = channel.instance_variable_get(field)
        state << child.instance_variables.sort.map { child.instance_variable_get(it) } if child
      end
      state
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

  def capture(trace = nil)
    nes = Optcarrot::NES.new(['--headless', ROM])
    nes.reset
    Array.new(FRAMES) { snapshot(nes, trace) }
  ensure
    nes&.dispose
  end

  # Run the generated Ruby dispatchers against spies before compiling them.
  # Compare targets, including channel identity, without touching device state.
  def test_bus_mapping
    nes = Optcarrot::NES.new(['--headless', ROM])
    nes.reset
    bus = RegisterMap.new
    cpu = nes.cpu
    reads = cpu.instance_variable_get(:@fetch)
    writes = cpu.instance_variable_get(:@store)
    prg = nes.instance_variable_get(:@rom).instance_variable_get(:@prg_ref)
    targets = Hash.new { |h, device| h[device] = Object.new }.compare_by_identity
    observed = nil
    (reads + writes).grep(Method).uniq.each do |handler|
      next if handler.receiver.equal?(cpu.ram) || handler.name == :poke_nop

      targets[handler.receiver].define_singleton_method(handler.name) { |*args| observed = [handler, args] }
    end
    native = targets[cpu]
    native.instance_variable_set(:@nrom, true)
    native.instance_variable_set(:@screen, targets[nes.ppu])
    native.instance_variable_set(:@apu, targets[nes.apu])
    native.instance_variable_set(:@pads, targets[nes.instance_variable_get(:@pads)])
    nes.apu.instance_variables.each do |name|
      targets[nes.apu].instance_variable_set(name, targets[nes.apu.instance_variable_get(name)])
    end
    native.define_singleton_method(:cartridge_fetch) { |addr| observed = [prg, [addr]] }
    native.singleton_class.class_eval(bus.cpu)
    targets[nes.ppu].singleton_class.class_eval(bus.video)
    targets[nes.apu].singleton_class.class_eval(bus.audio)

    ram_read = cpu.method(:peek_ram)
    ram_write = cpu.method(:poke_ram)
    direct_write = cpu.ram.method(:[]=)
    unused = Optcarrot::CPU.method(:poke_nop)
    mismatch = 0x10000.times.find do |addr|
      observed = nil
      native.fetch(addr)
      read = reads[addr].equal?(cpu.ram) ? ram_read : reads[addr]
      next true unless observed == [read, [addr]]

      observed = nil
      native.store(addr, 42)
      write = writes[addr] == direct_write ? ram_write : writes[addr]
      expected = write == unused ? nil : [write, [addr, 42]]
      observed != expected
    end
    assert_nil mismatch, "first CPU bus mismatch at #{mismatch}"
  ensure
    nes&.dispose
  end

  def test_background_lookups
    renderer = Class.new(Optcarrot::PPU)
    renderer.class_eval(Background.new.lookups)
    ppu = renderer.allocate
    random = Random.new(123)
    banks = Array.new(2) { Array.new(1024) { random.rand(256) } }
    ppu.instance_variable_set(:@nmt_ref, banks * 2)
    ppu.send(:setup_lut)
    %i[name_lut attr_lut].each do |name|
      cache = ppu.instance_variable_get("@#{name}")
      mismatch = cache.each_index.find { |i| ppu.public_send(name, i) != cache[i] }
      assert_nil mismatch, "first mismatch in #{name} at #{mismatch}"
    end
  end

  def test_frames_and_entry_point
    assert_predicate FRAMES, :positive?
    refute_nil Optcarrot::NES.instance_method(:step).source_location
    edges = address_edges
    assert_operator edges.size, :>, 1
    buttons = controller_reads
    transfers = [0x0f, 0x4f, 0x8f].to_h { |control| [control, dmc_dma(control)] }
    dma = sprite_dma
    mapped_dma = sprite_dma(mapper: true)
    assert_equal 0x75, mapped_dma.last[0x20]
    wrapped_dma = sprite_dma(7)
    assert_equal 0x75, dma.last[0x20]
    opcodes = instructions
    assert_equal [0x56, 0x56], mirrored_read
    clocks = oscillator_clocks
    assert_equal 15, clocks.first
    samples = channel_samples
    reference = capture
    require_relative 'lib/optcarrot_kikyo'
    GC.compact if GC.respond_to?(:compact)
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
    instructions.each_with_index do |state, i|
      expected = opcodes[i]
      label = format('opcode %02x, seed %d', i % 256, i / 256)
      assert_equal expected.first, state.first, label
      assert_equal expected.last, state.last, label
    end
    assert_equal edges, address_edges
    assert_equal samples, channel_samples
    calls = []
    trace = TracePoint.new(:call) { |event| calls << [event.defined_class, event.method_id] }
    assert_equal buttons, controller_reads(trace)
    assert_equal [0x56, 0x56], mirrored_read(trace)
    assert_equal clocks, oscillator_clocks(trace)
    transfers.each { |control, state| assert_equal state, dmc_dma(control, trace) }
    assert_equal mapped_dma, sprite_dma(mapper: true)
    assert_equal dma, sprite_dma(0, trace)
    assert_equal wrapped_dma, sprite_dma(7, trace)
    capture(trace).each_with_index { |frame, i| assert_equal reference[i], frame, "frame #{i}" }
    assert_empty calls.uniq, 'Ruby methods called during native frames'

    invalid = Optcarrot::NES.new(['--headless', ROM])
    begin
      invalid.reset
      ppu = invalid.ppu
      ppu.instance_variable_set(:@sp_addr, 256)
      assert_raises(RangeError) { ppu.run }
      ppu.instance_variable_set(:@sp_addr, 255)
      ppu.instance_variable_set(:@sp_phase, nil)
      assert_raises(RangeError) { ppu.run }
      ppu.instance_variable_set(:@sp_addr, 0)
      ppu.instance_variable_set(:@sp_buffered, ppu.instance_variable_get(:@sp_limit))
      ppu.instance_variable_set(:@sp_phase, nil)
      assert_raises(RangeError) { ppu.run }
    ensure
      invalid.dispose
    end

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
