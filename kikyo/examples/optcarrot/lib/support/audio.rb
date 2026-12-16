# frozen_string_literal: true

module Optcarrot
  class APU
    class Samples
      attr_accessor :handle #: Host::value_t

      #: () -> u32
      def size = Host.length(@handle)

      #: (i32 value) -> void
      def <<(value) = Host.append_sample(@handle, value)

      #: () -> void
      def clear = Host.array_clear(@handle)

      #: (Samples other) -> void
      def concat(other) = Host.concat(@handle, other.handle)
    end
  end
end
