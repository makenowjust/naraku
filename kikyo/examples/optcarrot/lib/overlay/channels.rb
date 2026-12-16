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

    class Triangle
      def sample
        if @active
          if @timer < @rate
            sum = @timer * WAVE_FORM[@step]
            left = @rate - @timer
            loop do
              @step = (@step + 1) & 31
              span = [left, @freq].min
              sum += span * WAVE_FORM[@step]
              break if left <= @freq

              left -= @freq
            end
            @timer = @freq - left
            @amp = ((sum * CHANNEL_OUTPUT_MUL) + (@rate / 2)) / @rate * 3
          else
            @timer -= @rate
            @amp = WAVE_FORM[@step] * CHANNEL_OUTPUT_MUL * 3
          end
        else
          return 0 if @amp < CHANNEL_OUTPUT_DECAY

          @amp -= CHANNEL_OUTPUT_DECAY
          @step = 0
        end
        @amp
      end
    end

    class Noise
      def sample
        if @timer >= @rate
          @timer -= @rate
          return @active && @bits.even? ? @envelope.output * 2 : 0
        end

        sum = @bits.even? ? @timer : 0
        left = @rate - @timer
        loop do
          feedback = (@bits ^ (@bits >> @tap)) & 1
          @bits = (@bits >> 1) | (feedback << 14)
          if @bits.even?
            span = [left, @freq].min
            sum += span
          end
          break if left <= @freq

          left -= @freq
        end
        @timer = @freq - left
        return 0 unless @active

        ((sum * @envelope.output) + (@rate / 2)) / @rate * 2
      end
    end
  end
end
