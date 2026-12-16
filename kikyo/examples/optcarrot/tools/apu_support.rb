# frozen_string_literal: true

# Transfer both register and sampling state at the CPU and Ruby boundaries.
module APUSupport
  CLOCK = %i[rate fixed].freeze
  STATE = %i[active freq timer].freeze
  CHANNELS = {
    Pulse: [CLOCK, STATE + %i[form step amp valid_freq wave_length sweep_increase sweep_count sweep_shift sweep_rate sweep_reload]],
    Triangle: [CLOCK, STATE + %i[step amp linear_counter linear_counter_start linear_counter_load wave_length status]],
    Noise: [CLOCK + [:tap], STATE + %i[bits shifter]],
    DMC: [[:cur_sample], [:lin_sample]],
    Envelope: [[], %i[constant looping count reset volume_base volume output]],
    LengthCounter: [[], %i[enabled count]],
  }.freeze

  ACCESSORS = { step: :position, reset: :restart, volume: :level, output: :volume }.freeze

  def self.accessor(field) = ACCESSORS.fetch(field, field)

  def self.read(field)
    case field
    when :status then 'Host.reload(device) ? :reload : :counting'
    when :tap then 'Host.byte(Host.shifter(device), 2) == 1 ? 6 : 1'
    else "Host.#{accessor(field)}(device)"
    end
  end

  DMA = %i[cur_sample freq loop irq_enable out_dac out_active out_shifter out_buffer dma_buffered
           dma_buffer dma_address dma_length_counter regs_address regs_length_counter].freeze

  def self.generate
    transfers = CHANNELS.map { |name, (inputs, registers)| [name, '', inputs, registers] }
    transfers << [:DMC, '_dma', [], DMA]
    classes = transfers.map do |name, suffix, inputs, registers|
      restore = (inputs + registers).map { "@#{it} = #{read(it)}" }
      restore[0] += ' unless @attached' if name == :DMC && suffix.empty?
      save = registers.map do |field|
        next 'Host.set_reload(@device, @status == :reload)' if field == :status

        "Host.set_#{accessor(field)}(@device, @#{field})"
      end
      if inputs.include?(:fixed)
        children = name == :Triangle ? [:length_counter] : %i[length_counter envelope]
        children.each do |field|
          restore << "@#{field}.restore(Host.#{field}(device))"
          save << "@#{field}.save"
        end
      end
      <<~RUBY
        class #{name}
          #: (Host::value_t device) -> void
          def restore#{suffix}(device)
            @device = device
            #{restore.join("\n    ")}
          end

          #: () -> void
          def save#{suffix}
            #{save.join("\n    ")}
          end
        end
      RUBY
    end
    body = classes.join("\n").gsub(/^(?=.)/, '    ')
    "module Optcarrot\n  class APU\n#{body}  end\nend\n"
  end
end
