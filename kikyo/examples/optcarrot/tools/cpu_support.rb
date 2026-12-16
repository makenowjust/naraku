# frozen_string_literal: true

# Expose the original clock constants and synchronize registers at calls
# that still run in the upstream Ruby CPU.
class CPUSupport
  REGISTERS = %w[_a _x _y _pc _sp _p_d _p_i _p_c _p_nz _p_v addr data clk clk_target clk_frame clk_nmi clk_irq irq_flags jammed].freeze

  def self.generate(host)
    host.field(:jammed, :bool)
    (REGISTERS - %w[data jammed]).each { host.field(it, :u32) }
    # SBX retains a signed difference in the scratch register.
    host.define(:data, [:value], :u32, 'rb_ivar_get(unbox(x0), rb_intern("@data"))')
    host.define(:set_data, %i[value u32], :void, 'rb_ivar_set(unbox(x0), rb_intern("@data"), INT2NUM((int32_t)x1))')
    host.field(:fetch_map, ivar: :fetch)
    host.field(:ram)
    host.call(:store, %i[u32 u32])
    host.call(:fetch, [:u32], :u32)
    host.define(:array_value, [:value], :bool, 'RB_TYPE_P(unbox(x0), T_ARRAY) ? Qtrue : Qfalse')
    <<~RUBY
      module Optcarrot
        class CPU
          #{(1..8).map { |i| "CLK_#{i} = #{Optcarrot::CPU.const_get("CLK_#{i}")}" }.join("\n    ")}

          def load_registers
            @apu.restore_clock
            #{REGISTERS.map { |name| "@#{name} = Host.#{name}(@device)" }.join("\n      ")}
          end

          def save_registers
            @apu.save_clock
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
