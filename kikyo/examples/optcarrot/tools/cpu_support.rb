# frozen_string_literal: true

# Expose the original clock constants and synchronize registers at calls
# that still run in the upstream Ruby CPU.
class CPUSupport
  REGISTERS = %w[_a _x _y _pc _p_c _p_nz _p_v addr data clk clk_target clk_frame].freeze
  METHODS = %w[fetch imm zpg zpg_reg zpg_x zpg_y store_zpg _sta _stx _sty _cmp _cpx _cpy
               _bne _beq _bmi _bpl _bcs _bcc _bvs _bvc _rol _ror].freeze

  def self.generate(host)
    REGISTERS.each { host.field(it, :u32) }
    host.field(:fetch_map, ivar: :fetch)
    host.field(:ram)
    host.call(:fetch, [:u32], :u32)
    host.define(:array_value, [:value], :bool, 'RB_TYPE_P(unbox(x0), T_ARRAY) ? Qtrue : Qfalse')
    <<~RUBY
      module Optcarrot
        class CPU
          #{(1..8).map { |i| "CLK_#{i} = #{Optcarrot::CPU.const_get("CLK_#{i}")}" }.join("\n    ")}

          def load_registers
            #{REGISTERS.map { |name| "@#{name} = Host.#{name}(@device)" }.join("\n      ")}
          end

          def save_registers
            #{REGISTERS.map { |name| "Host.set_#{name}(@device, @#{name})" }.join("\n      ")}
            Host.set_opcode(@device, @opcode)
          end

          def compare(register)
            diff = register + 256 - @data
            @_p_nz = diff & 0xff
            @_p_c = register >= @data ? 1 : 0
          end
        end
      end
    RUBY
  end
end
