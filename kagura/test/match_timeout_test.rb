# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require 'kagura'
require 'timeout'

# The time limit of a search: the smaller of the host's limit and
# `(*timeout=...)` when the pattern is made, replaced by the `timeout:` given
# to a search. A search that runs past it stops with `Kagura::MatchTimeout`.
class KaguraMatchTimeoutTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  # A pattern that takes a time exponential in the length of a run of `a`
  # that it does not match (each `a` is read by either side of `|`). With 16
  # of them, a matching from the beginning takes over a second without a
  # limit, and a search about two: much longer than the limits of the tests,
  # yet short enough that a limit that does not work fails the tests instead
  # of hanging them.
  SLOW = '(a|a)*b'
  SLOW_STRING = ('a' * 16).b

  def compile(pattern, **) = Kagura::Regexp.new(pattern.b, UTF_8, **)

  # Runs the block, stopped after 10 seconds anyway, so that a search that
  # runs on fails the test instead of hanging it.
  def guarded(&) = Timeout.timeout(10, &)

  # The block stops with `MatchTimeout`, well within a second.
  def assert_times_out(&)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_raises(Kagura::MatchTimeout) { guarded(&) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
  end

  def test_timeout_of_the_pattern
    regexp = compile("(*timeout=0.05)#{SLOW}")
    assert_times_out { regexp.search(SLOW_STRING, UTF_8) }
    assert_times_out { regexp.search(SLOW_STRING, UTF_8, SLOW_STRING.bytesize, direction: :backward) }
    assert_times_out { regexp.match_at(SLOW_STRING, UTF_8, 0) }
    assert_times_out { regexp.matches(SLOW_STRING, UTF_8).to_a }
  end

  def test_timeout_of_the_host
    regexp = compile(SLOW, timeout: 0.05)
    assert_times_out { regexp.search(SLOW_STRING, UTF_8) }
    assert_times_out { regexp.match_at(SLOW_STRING, UTF_8, 0) }
  end

  # The pattern does not loosen the host's limit.
  def test_smaller_of_the_host_and_the_pattern
    assert_nil compile('a').match_timeout_ns
    assert_equal 500_000_000, compile('(*timeout=0.5)a').match_timeout_ns
    assert_equal 500_000_000, compile('a', timeout: 0.5).match_timeout_ns
    assert_equal 50_000_000, compile('(*timeout=10)a', timeout: 0.05).match_timeout_ns
    assert_equal 50_000_000, compile('(*timeout=0.05)a', timeout: 10).match_timeout_ns
    assert_times_out { compile("(*timeout=10)#{SLOW}", timeout: 0.05).search(SLOW_STRING, UTF_8) }
    assert_times_out { compile("(*timeout=0.05)#{SLOW}", timeout: 10).search(SLOW_STRING, UTF_8) }
  end

  # The `timeout:` of a search replaces the limit of the pattern, also when
  # it is larger. The search of 13 `a` takes about a tenth of a second: longer
  # than the limit of the pattern, and shorter than the one of the search.
  def test_timeout_of_a_search
    regexp = compile('(*timeout=0.01)(a|a)*c|a*b')
    string = "#{'a' * 13}b".b
    assert_times_out { regexp.search(string, UTF_8) }
    assert_equal [0, 14], guarded { regexp.search(string, UTF_8, timeout: 10) }.range
    assert_equal [0, 14], guarded { regexp.match_at(string, UTF_8, 0, timeout: 10) }.range
    assert_equal([[0, 14]], guarded { regexp.matches(string, UTF_8, timeout: 10).map(&:range) })

    regexp = compile("(*timeout=10)#{SLOW}")
    assert_times_out { regexp.search(SLOW_STRING, UTF_8, timeout: 0.05) }
    assert_times_out { regexp.match_at(SLOW_STRING, UTF_8, 0, timeout: 0.05) }
    assert_times_out { regexp.matches(SLOW_STRING, UTF_8, timeout: 0.05).to_a }
  end

  # Each search of the successive matches has the limit of its own: each
  # search of a run of 6 `a` takes about a millisecond, and all 200 of them
  # take longer than the limit.
  def test_matches_by_search
    string = ("#{'a' * 6}b" * 200).b
    regexp = compile('(*timeout=0.05)(a|a)*c|a*b')
    assert_equal(200, guarded { regexp.matches(string, UTF_8).count })
    assert_equal(200, guarded { compile('(a|a)*c|a*b').matches(string, UTF_8, timeout: 0.05).count })
  end

  def test_match_within_the_limit
    assert_equal [0, 1], compile('(*timeout=1)a').search('a'.b, UTF_8).range
    assert_equal [0, 1], compile('a', timeout: 1).match_at('a'.b, UTF_8, 0).range
  end

  # A limit is a positive number of seconds; the infinity is no limit.
  def test_invalid_timeouts
    assert_raises(ArgumentError) { compile('a', timeout: 0) }
    assert_raises(ArgumentError) { compile('a', timeout: -1) }
    assert_raises(TypeError) { compile('a', timeout: '1') }
    assert_raises(ArgumentError) { compile('a').search('a'.b, UTF_8, timeout: 0) }
    assert_nil compile('a', timeout: Float::INFINITY).match_timeout_ns
    assert_equal [0, 1], compile('(*timeout=1)a').search('a'.b, UTF_8, timeout: Float::INFINITY).range
  end
end
