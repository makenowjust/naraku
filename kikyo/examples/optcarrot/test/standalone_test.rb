# frozen_string_literal: true

require 'English'
require 'open3'
require 'tempfile'
require_relative 'test_helper'

class StandaloneTest < OptcarrotTest
  RUNNER = OptcarrotExample::RUNNER

  def test_compiled_initialization
    source = File.read(File.join(File.dirname(RUNNER), 'optcarrot.c'))
    setup = source.split('static void oc_setup(', 2).fetch(1)
    assert_includes setup, 'oc_nes_init(ctx, arena, boot->nes, conf);'
    %w[cpu apu ppu pads].each do |klass|
      refute_includes setup, "oc_#{klass}_init("
      assert_includes source, "void oc_#{klass}_init("
      assert_includes source, "void oc_#{klass}_reset("
    end
    assert_includes source, 'void oc_rom_initialize('
    assert_includes source, 'oc_rom_parse_header(ctx,'
    assert_includes source, 'oc_ppu_set_nametables(ctx, arena, self->ppu, self->mirroring);'
    assert_includes source, 'oc_ppu_set_chr_mem(self->ppu, self->chr_ref, self->chr_ram);'
    assert_includes setup, 'oc_nes_reset(ctx, arena, boot->nes);'
    refute_includes source, 'calls[i].addresses'
  end

  def test_frames
    compare_frames(ROM)
  end

  def test_audio_formats
    compare_frames(ROM, '--audio-sample-rate=11050', '--audio-bit-depth=8')
    compare_frames(ROM, '--audio-sample-rate', '48000', '--audio-bit-depth', '16')
  end

  def test_sprite_limit
    with_sprite_rom do |path|
      compare_frames(path, '--sprite-limit')
      compare_frames(path, '--no-sprite-limit')
    end
  end

  def test_invalid_options
    [
      %w[--audio-sample-rate 11049], %w[--audio-sample-rate 4294967296],
      %w[--audio-sample-rate -1], %w[--audio-sample-rate 48000Hz],
      %w[--audio-bit-depth 24], %w[--audio-bit-depth], %w[--trace]
    ].each do |options|
      output, status = Open3.capture2e(RUNNER, '--benchmark', *options, ROM)
      assert_equal 1, status.exitstatus
      assert_includes output, 'usage:'
    end
  end

  def compare_frames(path, *options)
    nes = UPSTREAM.new(['--headless', *options, path])
    nes.reset
    IO.popen([RUNNER, '--trace', *options, path], 'rb') do |io|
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
      [image[0, 15], image[0...-1], image.dup.tap { it.setbyte(6, 0x50) }].each do |bytes|
        File.binwrite(file.path, bytes)
        _, status = Open3.capture2e(RUNNER, '--benchmark', file.path)
        assert_equal 1, status.exitstatus
      end
    end
  end
end
