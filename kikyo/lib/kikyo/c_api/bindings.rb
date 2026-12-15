# frozen_string_literal: true

require_relative '../types'

module Kikyo
  class CApi
    # Information that a C declaration alone cannot supply.
    class Bindings
      attr_reader :types, :lists, :strings, :fixed_outputs, :array_field_lengths, :range, :error, :located_error

      def initialize(types: {}, lists: {}, strings: nil, fixed_outputs: {}, array_field_lengths: {}, range: nil,
                     error: nil, located_error: nil)
        @types = types
        @lists = lists
        @strings = strings
        @fixed_outputs = fixed_outputs
        @array_field_lengths = array_field_lengths
        @range = range
        @error = error
        @located_error = located_error
      end
    end
  end
end
