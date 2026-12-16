# frozen_string_literal: true

module Optcarrot
  class APU
    class DMC
      #: (u32 data) -> void
      def write_dac(data)
        @out_dac = data & 127
        update
      end
    end

    class Triangle
      #: () -> u64
      def wave
        @step < 16 ? @step : 31 - @step
      end
    end
  end
end
