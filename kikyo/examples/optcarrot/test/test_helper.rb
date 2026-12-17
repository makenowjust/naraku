# frozen_string_literal: true

require 'minitest/autorun'
require 'tempfile'
require_relative '../rakelib/config'
require_relative 'support/native_nes'

$LOAD_PATH.unshift(File.join(OptcarrotExample::UPSTREAM, 'lib'))
require 'optcarrot'

class OptcarrotTest < Minitest::Test
  UPSTREAM = Optcarrot::NES
  ROM = File.join(OptcarrotExample::UPSTREAM, 'examples/Lan_Master.nes')
  FRAMES = Integer(ENV.fetch('FRAMES', '180'))

  def with_sprite_rom
    # Wait for two vertical blanks, set sprite color 1 and put nine opaque
    # sprites on the same scanline. The ninth disappears with the limit on.
    program = [0x2c, 2, 0x20, 0x10, 0xfb] * 2
    write = ->(reg, value) { program.push(0xa9, value, 0x8d, reg, 0x20) }
    write.call(6, 0x3f)
    write.call(6, 0x11)
    write.call(7, 0x16)
    write.call(3, 0)
    9.times { |i| [40, 0, 0, 16 + (i * 8)].each { write.call(4, it) } }
    write.call(1, 0x14)
    program.push(0x4c, program.size, 0x80)
    prg = program.pack('C*').ljust(16_384, "\0")
    prg[0x3ffc, 2] = [0x8000].pack('v')
    chr = ("\xff".b * 8).ljust(8192, "\0")
    Tempfile.create(['sprites', '.nes']) do |file|
      File.binwrite(file.path, "NES\x1a\x01\x01".b.ljust(16, "\0") + prg + chr)
      yield file.path
    end
  end

  def with_native_nes
    nes = UPSTREAM.new(['--headless', ROM])
    nes.reset
    NativeNES.open(ROM) { |native| yield nes, native }
  ensure
    nes&.dispose
  end
end
