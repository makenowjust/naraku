# frozen_string_literal: true

# Transfer both register and sampling state at the CPU and Ruby boundaries.
module APUSupport
  CLOCK = %i[rate fixed].freeze
  STATE = %i[active freq timer].freeze
  # Each entry lists read-only fields, writable registers and nested devices.
  DEVICES = {
    APU: [%i[fixed_clock settings_rate rate_clock buffer],
          %i[frame_divider oscillator_clocks rate_counter frame_counter dmc_clock frame_irq_repeat frame_irq_clock], [:mixer]],
    Mixer: [[], %i[acc prev next], %w[pulse_0 pulse_1 triangle noise dmc]],
    Pulse: [CLOCK, STATE + %i[form step amp valid_freq wave_length sweep_increase sweep_count sweep_shift sweep_rate sweep_reload],
            %i[length_counter envelope]],
    Triangle: [CLOCK, STATE + %i[step amp linear_counter linear_counter_start linear_counter_load wave_length status], [:length_counter]],
    Noise: [CLOCK, STATE + %i[bits shifter], %i[length_counter envelope]],
    DMC: [[], %i[lin_sample cur_sample freq loop irq_enable out_dac out_active out_shifter out_buffer dma_buffered
                 dma_buffer dma_address dma_length_counter regs_address regs_length_counter]],
    Envelope: [[], %i[constant looping count reset volume_base volume output]],
    LengthCounter: [[], %i[enabled count]],
  }.freeze

  ACCESSORS = { 'pulse_0' => :pulse_a, 'pulse_1' => :pulse_b, next: :feedback, step: :position, reset: :restart, volume: :level, output: :volume }.freeze

  def self.accessor(field) = ACCESSORS.fetch(field, field)

  def self.read(field)
    case field
    when :status then 'Host.reload(device) ? :reload : :counting'
    else "Host.#{accessor(field)}(device)"
    end
  end

  # Let upstream install its own register mappings on a recording CPU.
  class RegisterMap
    def initialize
      @writes = {}
    end

    def add_mappings(address, _read, write)
      @writes[address] = write
    end

    def generate
      apu = Optcarrot::APU.new(nil, self, 44_100, 16)
      apu.reset_mapping
      receivers = apu.instance_variables.to_h { |name| [apu.instance_variable_get(name), "#{name}."] }
      receivers[apu] = ''
      arms = @writes.map do |address, write|
        target = receivers.fetch(write.receiver)
        "when 0x#{address.to_s(16)} then #{target}#{write.name}(addr, data)"
      end
      <<~RUBY
        #: (u32 addr, u32 data) -> void
        def write_audio(addr, data)
          case addr
          #{arms.join("\n  ")}
          end
        end
      RUBY
    end
  end

  def self.slot(field)
    %i[oscillator_clocks form shifter buffer].include?(field) ? "@#{field}.handle" : "@#{field}"
  end

  def self.generate
    classes = DEVICES.map do |name, (inputs, registers, children)|
      root = name == :APU
      suffix = root ? '_clock' : ''
      restore = (inputs + registers).map { "#{slot(it)} = #{read(it)}" }
      restore << '@output.handle = Host.output(device)' if root
      save = registers.map do |field|
        next 'Host.set_reload(@device, @status == :reload)' if field == :status

        "Host.set_#{accessor(field)}(@device, #{slot(field)})"
      end
      children&.each do |field|
        restore << "@#{field}.restore(#{read(field)})"
        save << "@#{field}.save"
      end
      methods = <<~RUBY
        #: (#{'Host::value_t device' unless root}) -> void
        def restore#{suffix}#{'(device)' unless root}
          #{root ? 'device = @device' : '@device = device'}
          #{restore.join("\n  ")}
        end

        #: () -> void
        def save#{suffix}
          #{save.join("\n  ")}
        end
      RUBY
      root ? methods : "class #{name}\n#{methods.gsub(/^(?=.)/, '  ')}end\n"
    end
    classes << RegisterMap.new.generate
    classes << <<~RUBY
      class Triangle
        WAVE_FORM = #{Optcarrot::APU::Triangle::WAVE_FORM.inspect} #: Array[u32]
      end
    RUBY
    body = classes.join("\n").gsub(/^(?=.)/, '    ')
    "module Optcarrot\n  class APU\n#{body}  end\nend\n"
  end
end
