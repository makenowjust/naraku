# frozen_string_literal: true

# Expose the original clock constants and synchronize registers at calls
# that still run in the upstream Ruby CPU.
class CPUSupport
  REGISTERS = %w[_a _x _y _pc _sp _p_d _p_i _p_c _p_nz _p_v addr data clk clk_target clk_frame clk_nmi clk_irq irq_flags jammed].freeze

  def self.generate
    <<~RUBY
      module Optcarrot
        class CPU
          #{(1..8).map { |i| "CLK_#{i} = #{Optcarrot::CPU.const_get("CLK_#{i}")}" }.join("\n    ")}

      #{RegisterMap.new.io.lines.map { "    #{it}" }.join}
          def load_registers
            @apu.restore_clock unless @nrom
            #{REGISTERS.map { |name| "@#{name} = Host.#{name}(@device)" }.join("\n      ")}
          end

          def save_registers
            @apu.save_clock unless @nrom
            #{REGISTERS.map { |name| "Host.set_#{name}(@device, @#{name})" }.join("\n      ")}
            Host.set_opcode(@device, @opcode)
          end
        end
      end
    RUBY
  end
end
