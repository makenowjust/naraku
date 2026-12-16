# frozen_string_literal: true

require_relative 'device_loops'

# All devices share one native state. NROM has no mapper vsync work.
class StandaloneLoops < DeviceLoops
  def generate
    frame = Upstream.new(Optcarrot::NES).original(:step).body.body.map(&:slice)
    tick = frame.index { it.start_with?('@input.tick(') } or raise 'missing NES input tick'
    <<~RUBY
      module Optcarrot
        class NES
          def step
      #{indent((frame.take(tick) - ['@rom.vsync']).join("\n"), 6)}
          end
        end
        class CPU
          def run
      #{indent(translate(Optcarrot::CPU), 6)}
          end
      #{indent(@bus.cpu, 4)}
      #{indent(bus_methods, 4)}
        end
        class PPU
      #{indent(@background.overlays(standalone: true), 4)}
          def run
            line = 0 #: u32
            make_sure_invariants
      #{indent(translate(Optcarrot::PPU), 6)}
          end
        end
      end
    RUBY
  end

  def frame_support
    <<~RUBY
      module Optcarrot
        class CPU
          #{(1..8).map { |i| "CLK_#{i} = #{Optcarrot::CPU.const_get("CLK_#{i}")}" }.join("\n    ")}

          #: (u32 addr) -> u32
          def cartridge_fetch(addr) = @prg[addr & 0x7fff]
        end
        class PPU
      #{indent(@background.lookups, 4)}
      #{indent(@bus.video, 4)}
        end
        class APU
      #{indent(@bus.audio, 4)}
          class Triangle
            WAVE_FORM = #{Optcarrot::APU::Triangle::WAVE_FORM.inspect} #: Array[u32]
          end
        end
      end
    RUBY
  end

  private

  def read(name) = "@#{name}"
  def sync_call(receiver, clock) = "#{receiver}.sync(#{clock})"
end
