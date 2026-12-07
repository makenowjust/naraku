# frozen_string_literal: true

module Kagura
  # An error of a pattern found when it is compiled. It becomes a
  # `Naraku::ParseError`.
  class PatternError < StandardError
    attr_reader :code, :offset, :length

    def initialize(code, offset, length)
      @code = code
      @offset = offset
      @length = length
      super("error #{code} at #{offset}")
    end
  end
end
