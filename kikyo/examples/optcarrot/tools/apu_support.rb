# frozen_string_literal: true

# Generate the channel state transfers around each batch of samples. Only
# registers advanced by sample need to be written back to the Ruby device.
module APUSupport
  CLOCK = %i[active rate freq].freeze
  CHANNELS = {
    Pulse: [CLOCK + %i[form volume], %i[timer step amp]],
    Triangle: [CLOCK, %i[timer step amp]],
    Noise: [CLOCK + %i[volume tap], %i[timer bits]],
    DMC: [[:cur_sample], [:lin_sample]],
  }.freeze

  def self.accessor(field) = field == :step ? :position : field

  def self.read(field)
    case field
    when :volume then 'Host.volume(Host.envelope(device))'
    when :tap then 'Host.byte(Host.shifter(device), 2) == 1 ? 6 : 1'
    else "Host.#{accessor(field)}(device)"
    end
  end

  def self.generate
    classes = CHANNELS.map do |name, (inputs, registers)|
      restore = (inputs + registers).map { "@#{it} = #{read(it)}" }
      save = registers.map { "Host.set_#{accessor(it)}(@device, @#{it})" }
      <<~RUBY
        class #{name}
          #: (Host::value_t device) -> void
          def restore(device)
            @device = device
            #{restore.join("\n    ")}
          end

          #: () -> void
          def save
            #{save.join("\n    ")}
          end
        end
      RUBY
    end
    body = classes.join("\n").gsub(/^(?=.)/, '    ')
    "module Optcarrot\n  class APU\n#{body}  end\nend\n"
  end
end
