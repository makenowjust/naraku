# frozen_string_literal: true

module Kagura
  class MatchTimeout < StandardError
    def initialize(msg = 'the matching ran past its time limit')
      super
    end
  end
end
