# frozen_string_literal: true

# Optcarrot oscillator sampling (see ../../LICENSE.md). Keep timers nonnegative
# by consuming the interval remaining in a sample after each transition.
module Optcarrot
  class APU
    class Pulse
      def sample
        if @active
          if @timer < @rate
            sum = @timer >> Host.byte(@form, @step)
            left = @rate - @timer
            loop do
              @step = (@step + 1) & 7
              span = [left, @freq].min
              sum += span >> Host.byte(@form, @step)
              break if left <= @freq

              left -= @freq
            end
            @timer = @freq - left
            @amp = ((sum * @envelope.output) + (@rate / 2)) / @rate
          else
            @timer -= @rate
            @amp = @envelope.output >> Host.byte(@form, @step)
          end
        else
          if @timer < @rate
            remaining = @rate - @timer
            count = (remaining + @freq - 1) / @freq
            @step = (@step + count) & 7
            @timer = (count * @freq) - remaining
          else
            @timer -= @rate
          end
          return 0 if @amp < CHANNEL_OUTPUT_DECAY

          @amp -= CHANNEL_OUTPUT_DECAY
        end
        @amp
      end
    end
  end
end
