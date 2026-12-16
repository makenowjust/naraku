# frozen_string_literal: true

# Generate the channel state transfers around each batch of samples. Only
# registers advanced by sample need to be written back to the Ruby device.
module APUSupport
  CLOCK = %i[active rate freq].freeze
  CHANNELS = {
    Pulse: [CLOCK + %i[form amplitude], %i[timer step amp]],
    Triangle: [CLOCK, %i[timer step amp]],
    Noise: [CLOCK + %i[amplitude tap], %i[timer bits]],
    DMC: [[:cur_sample], [:lin_sample]],
    Envelope: [[], %i[constant looping count reset volume_base volume output]],
    LengthCounter: [[], %i[enabled count]],
  }.freeze

  ACCESSORS = { step: :position, reset: :restart, volume: :level, output: :volume }.freeze

  def self.accessor(field) = ACCESSORS.fetch(field, field)

  def self.read(field)
    case field
    when :amplitude then 'Host.volume(Host.envelope(device))'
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
      save = registers.map { "Host.set_#{accessor(it)}(@device, @#{it})" }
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
