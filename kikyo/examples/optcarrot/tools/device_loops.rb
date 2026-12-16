# frozen_string_literal: true

# Use Optcarrot's own opcode and clock tables. Keep the control flow in Ruby
# for Kikyo and specialize the bus for NROM.
class DeviceLoops
  def initialize(maps)
    @maps = maps
  end

  def generate
    <<~RUBY
      module Optcarrot
        class CPU
      #{indent(run(Optcarrot::CPU), 4)}
        end
        class PPU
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
        class APU
          class Triangle
            WAVE_FORM = #{Optcarrot::APU::Triangle::WAVE_FORM.inspect} #: Array[u32]
          end
        end
      end
    RUBY
  end

  private

  # Upstream installs singleton methods on individual devices. Kikyo
  # compiles one instance method for all machines of the same type.
  def run(klass, options = [])
    source = klass::OptimizedCodeBuilder.new(0, options).build
    source.sub!(/\Adef self\.run\b/, 'def run') or raise "unexpected #{klass} builder output"
    source
  end

  def indent(code, spaces) = code.gsub(/^(?=.)/, ' ' * spaces)
end
