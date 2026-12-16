# frozen_string_literal: true

require 'English'
require 'minitest/autorun'
require 'open3'
require 'tempfile'
require_relative '../../../build/optcarrot-upstream/lib/optcarrot'

class StandaloneTest < Minitest::Test
  RUNNER = File.expand_path('../../../build/kikyo-optcarrot-standalone/optcarrot', __dir__)
  ROM = File.expand_path('../../../build/optcarrot-upstream/examples/Lan_Master.nes', __dir__)

  def test_symbolic_reset
    require_relative '../../lib/kikyo'
    require_relative 'tools/initialization'
    paths = %w[nes cpu ppu apu pad rom].map { File.expand_path("../lib/optcarrot/#{it}.rb", File.dirname(ROM)) }
    guard = TracePoint.new(:c_call, :call) do |event|
      next unless %i[new allocate].include?(event.method_id) && event.self.is_a?(Class)
      next unless event.self.name&.start_with?('Optcarrot::')

      flunk "unexpected device allocation: #{event.self}"
    end
    nes, calls = guard.enable { Initialization.new(paths).run }
    cpu = nes.fields.fetch(:cpu)
    assert_same cpu, nes.fields.fetch(:ppu).fields.fetch(:cpu)
    assert_same nes.fields.fetch(:apu), cpu.fields.fetch(:apu)
    assert_same cpu.fields.fetch(:ram), calls.first[1]
    assert_equal 37, calls.size
    refute nes.fields.fetch(:ppu).fields.key?(:name_lut)
  end

  def test_frames
    nes = Optcarrot::NES.new(['--headless', ROM])
    nes.reset
    IO.popen([RUNNER, '--trace', ROM], 'rb') do |io|
      180.times do |i|
        nes.step
        cpu = nes.cpu
        clocks = [cpu.current_clock, cpu.instance_variable_get(:@clk_total), cpu.next_frame_clock, cpu.instance_variable_get(:@_pc)]
        assert_equal clocks, io.read(32).unpack('Q*'), "clocks and PC at frame #{i + 1}"
        { video: nes.ppu.output_pixels, audio: nes.apu.output, ram: cpu.ram }.each do |key, values|
          expected = values.pack('l*')
          assert io.read(expected.bytesize) == expected, "#{key} at frame #{i + 1}"
        end
      end
      assert io.eof?
    end
    assert_predicate $CHILD_STATUS, :success?
  ensure
    nes&.dispose
  end

  def test_benchmark
    output, status = Open3.capture2(RUNNER, '--benchmark', ROM)
    assert_predicate status, :success?
    assert_match(/^checksum: 59662$/, output)
  end

  def test_rejects_unsupported_or_truncated_rom
    Tempfile.create('cart') do |file|
      image = File.binread(ROM)
      [image[0, 15], image[0...-1], image.dup.tap { it.setbyte(6, 0x10) }].each do |bytes|
        File.binwrite(file.path, bytes)
        _, status = Open3.capture2e(RUNNER, '--benchmark', file.path)
        assert_equal 1, status.exitstatus
      end
    end
  end
end
