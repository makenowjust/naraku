# frozen_string_literal: true

module Kagura
  # The clock is read once every `STEPS_PER_CLOCK_READING` steps, so that the
  # checks cost little and a search stops soon after the time.
  class Deadline
    STEPS_PER_CLOCK_READING = 1000

    def self.after(timeout_ns) = timeout_ns && new(now + timeout_ns)

    def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)

    def initialize(at_ns)
      @at_ns = at_ns
      @steps = 0
    end

    def step
      @steps += 1
      return if @steps < STEPS_PER_CLOCK_READING

      @steps = 0
      raise MatchTimeout if Deadline.now >= @at_ns
    end
  end
end
