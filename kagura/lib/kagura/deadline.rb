# frozen_string_literal: true

module Kagura
  # The time by which a search must end, on the monotonic clock. The
  # matching counts its steps (`#step`), and reads the clock once every
  # `STEPS_PER_CLOCK_READING` steps, so that the checks cost little and a
  # search stops soon after the time.
  class Deadline
    STEPS_PER_CLOCK_READING = 1000

    # The deadline `timeout_ns` nanoseconds from now, or `nil` (no deadline)
    # for `nil`.
    def self.after(timeout_ns) = timeout_ns && new(now + timeout_ns)

    def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)

    def initialize(at_ns)
      @at_ns = at_ns
      @steps = 0
    end

    # Counts a step of the matching. Raises `MatchTimeout` when the time has
    # passed (checked every `STEPS_PER_CLOCK_READING` steps).
    def step
      @steps += 1
      return if @steps < STEPS_PER_CLOCK_READING

      @steps = 0
      raise MatchTimeout if Deadline.now >= @at_ns
    end
  end
end
