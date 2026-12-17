# frozen_string_literal: true

require_relative '../checks'

module Kikyo
  class CEmitter
    module Checks
      private

      # The operands have already been evaluated in Ruby order. Test the
      # start before subtracting so an unsigned length cannot wrap around.
      def check_slice(check, array, start, length, source = nil)
        case check.failure
        when :abort
          invalid = "#{start} > #{array}->len || #{length} > #{array}->len - #{start}"
          invalid << " || #{source}->len != #{length}" if check.source
          @out.line("if (#{invalid}) abort();")
        when :assert
          assert_line("#{start} <= #{array}->len && #{length} <= #{array}->len - #{start}")
        end
      end
    end
  end
end
