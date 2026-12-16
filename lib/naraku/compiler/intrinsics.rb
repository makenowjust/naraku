# frozen_string_literal: true

module Naraku
  class Compiler
    module Intrinsics # :nodoc:
      # @kikyo c: ink_{T}_array_new_capacity
      #: [T] (usize _capacity) -> Array[T]
      def self.array_with_capacity(_capacity) = []
    end
  end
end
