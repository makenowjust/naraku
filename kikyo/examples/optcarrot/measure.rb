# frozen_string_literal: true

require 'digest/sha2'
require 'json'

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

mode, lib, rom, count = ARGV
frames = Integer(count)
start = now
case mode
when 'ruby' then require_relative 'kernels'
when 'kikyo' then require_relative '../../../build/optcarrot/optcarrot_native'
end
require File.join(lib, 'optcarrot')
load_time = now - start

tiles = Digest::SHA256.new
Optcarrot::PPU::TILE_LUT.each do |bank|
  raise 'invalid tile table' unless bank.size == 65_536 && bank.all? { it.size == 8 }

  tiles << bank.flatten.pack('C*')
end

nes = Optcarrot::NES.new(['--headless', rom])
nes.reset
video = Digest::SHA256.new
audio = Digest::SHA256.new
elapsed = 0.0
begin
  frames.times do
    start = now
    nes.step
    elapsed += now - start
    video << nes.ppu.output_pixels.pack('S<*')
    audio << nes.apu.output.pack('s<*')
  end
ensure
  nes.dispose
end
puts JSON.generate(load: load_time, fps: frames / elapsed, tiles: tiles.hexdigest, video: video.hexdigest, audio: audio.hexdigest)
