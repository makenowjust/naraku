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
    [cpu.map { nes.cpu.instance_variable_get(it) }, registers.map { nes.ppu.instance_variable_get(it) }, nes.ppu.instance_variable_get(:@sp_buffer).dup,
     nes.ppu.instance_variable_get(:@bg_pixels).dup, Digest::SHA256.hexdigest(nes.ppu.output_pixels.pack('S<*')),
     Digest::SHA256.hexdigest(nes.apu.output.pack('s<*')), nes.cpu.current_clock, nes.cpu.ram.pack('C*')]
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
