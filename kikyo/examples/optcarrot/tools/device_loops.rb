# frozen_string_literal: true

require_relative 'upstream'
require_relative 'background'

# Use Optcarrot's own opcode and clock tables. Keep the control flow in Ruby
# for Kikyo and specialize the bus for NROM.
class DeviceLoops
  def initialize(maps)
    @maps = maps
    @background = Background.new
  end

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
      #{indent(run(Optcarrot::CPU), 4)}
      #{indent(dmc_dma, 4)}
        end
        class PPU
      #{indent(@background.write, 4)}
      #{indent(run(Optcarrot::PPU, %i[clock_specialization fastpath]), 4)}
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
      #{indent(@maps.values.map(&:source).join, 4)}
        end
        class PPU
      #{indent(@background.lookups, 4)}
        end
        class APU
          class Triangle
            WAVE_FORM = #{Optcarrot::APU::Triangle::WAVE_FORM.inspect} #: Array[u32]
          end
        end
      end
    RUBY
  end

  private

  # DMC addresses are always in PRG. A full bus read would introduce a
  # cycle through the PPU and the APU clock in Kikyo's call graph.
  def dmc_dma
    method = Upstream.new(Optcarrot::CPU).original(:dmc_dma)
    fetch = method.breadth_first_search { |node| node.is_a?(Prism::CallNode) && node.name == :fetch }
    method.slice.sub(fetch.slice, "cartridge_fetch(#{fetch.arguments.slice})")
  end

  # Upstream installs singleton methods on individual devices. Kikyo
  # compiles one instance method for all machines of the same type.
  def run(klass, options = [])
    source = klass::OptimizedCodeBuilder.new(0, options).build
    source.sub!(/\Adef self\.run\b/, 'def run') or raise "unexpected #{klass} builder output"
    source
  end

  def indent(code, spaces) = code.gsub(/^(?=.)/, ' ' * spaces)
end
