# frozen_string_literal: true

module Naraku
  # @kikyo c_header: naraku.h, c_prefix: nk
  module C
  end

  # @kikyo c_header: naraku/internal/compiler_runtime.h, c_prefix: ink
  module Internal
  end

  class Compiler
    module Runtime # :nodoc:
      # @kikyo c: ink_{T}_array_new_capacity
      #: [T] (usize _capacity) -> Array[T]
      def self.array_with_capacity(_capacity) = []
    end
  end
end
