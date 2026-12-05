# frozen_string_literal: true

module Kagura
  # Raised when a matching runs past its time limit (see `Kagura::Regexp`).
  class MatchTimeout < StandardError
    def initialize(msg = 'the matching ran past its time limit')
      super
    end
  end
end
