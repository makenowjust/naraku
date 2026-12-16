# frozen_string_literal: true

# Transfer both register and sampling state at the CPU and Ruby boundaries.
module APUSupport
  CLOCK = %i[rate fixed].freeze
  STATE = %i[active freq timer].freeze
  # Each entry lists read-only fields, writable registers and nested devices.
  DEVICES = {
    APU: [[:fixed_clock], %i[rate_counter frame_counter dmc_clock frame_irq_repeat frame_irq_clock], [:mixer]],
    Mixer: [[], %i[acc prev next], %w[pulse_0 pulse_1 triangle noise dmc]],
    Pulse: [CLOCK, STATE + %i[form step amp valid_freq wave_length sweep_increase sweep_count sweep_shift sweep_rate sweep_reload],
            %i[length_counter envelope]],
    Triangle: [CLOCK, STATE + %i[step amp linear_counter linear_counter_start linear_counter_load wave_length status], [:length_counter]],
    Noise: [CLOCK + [:tap], STATE + %i[bits shifter], %i[length_counter envelope]],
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
    when :tap then 'Host.byte(Host.shifter(device), 2) == 1 ? 6 : 1'
    else "Host.#{accessor(field)}(device)"
    end
  end

  def self.generate
    classes = DEVICES.map do |name, (inputs, registers, children)|
      root = name == :APU
      suffix = root ? '_clock' : ''
      restore = (inputs + registers).map { "@#{it} = #{read(it)}" }
      save = registers.map do |field|
        next 'Host.set_reload(@device, @status == :reload)' if field == :status

        "Host.set_#{accessor(field)}(@device, @#{field})"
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
    body = classes.join("\n").gsub(/^(?=.)/, '    ')
    "module Optcarrot\n  class APU\n#{body}  end\nend\n"
  end
end
