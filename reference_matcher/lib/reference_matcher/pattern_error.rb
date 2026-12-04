# frozen_string_literal: true

module ReferenceMatcher
  # An error of a pattern found when it is compiled, at a span of it, with
  # the error code of the pattern (`NK_ERR_*` of `naraku_error.h`). It becomes
  # a `Naraku::ParseError`.
  class PatternError < StandardError
    attr_reader :error_code, :offset, :length

    def initialize(error_code, offset, length)
      @error_code = error_code
      @offset = offset
      @length = length
      super("error #{error_code} at #{offset}")
    end
  end
end
