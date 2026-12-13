# frozen_string_literal: true

module Naraku
  # @rbs %a{kikyo:c_header: naraku.h, c_prefix: nk}
  module C
  end

  # @rbs %a{kikyo:c_header: naraku/internal/compiler_runtime.h, c_prefix: ink}
  module Internal
  end

  class Compiler
    module Runtime # :nodoc:
      #: %a(kikyo:c: ink_{T}_array_new_capacity) [T] (usize _capacity) -> Array[T]
      def self.array_with_capacity(_capacity) = []
    end
  end
end
