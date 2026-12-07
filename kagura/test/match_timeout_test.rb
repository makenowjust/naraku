# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require 'kagura'
require 'timeout'

class KaguraMatchTimeoutTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  # Exponential in the number of `a`: with 16, a search takes about two
  # seconds without a limit, much longer than the limits of the tests, yet
  # short enough that a limit that does not work fails instead of hanging.
  SLOW = '(a|a)*b'
  SLOW_STRING = ('a' * 16).b

  def compile(pattern, **) = Kagura::Regexp.new(pattern.b, UTF_8, **)

  def guarded(&) = Timeout.timeout(10, &)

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

  def test_smaller_of_the_host_and_the_pattern
    assert_nil compile('a').match_timeout_ns
    assert_equal 500_000_000, compile('(*timeout=0.5)a').match_timeout_ns
    assert_equal 500_000_000, compile('a', timeout: 0.5).match_timeout_ns
    assert_equal 50_000_000, compile('(*timeout=10)a', timeout: 0.05).match_timeout_ns
    assert_equal 50_000_000, compile('(*timeout=0.05)a', timeout: 10).match_timeout_ns
    assert_times_out { compile("(*timeout=10)#{SLOW}", timeout: 0.05).search(SLOW_STRING, UTF_8) }
    assert_times_out { compile("(*timeout=0.05)#{SLOW}", timeout: 10).search(SLOW_STRING, UTF_8) }
  end

  # The search of 13 `a` takes about a tenth of a second: longer than the
  # limit of the pattern, and shorter than the one of the search.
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

  # Each search of a run of 6 `a` takes about a millisecond, and all 200 of
  # them take longer than the limit.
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

  def test_invalid_timeouts
    assert_raises(ArgumentError) { compile('a', timeout: 0) }
    assert_raises(ArgumentError) { compile('a', timeout: -1) }
    assert_raises(TypeError) { compile('a', timeout: '1') }
    assert_raises(ArgumentError) { compile('a').search('a'.b, UTF_8, timeout: 0) }
    assert_nil compile('a', timeout: Float::INFINITY).match_timeout_ns
    assert_equal [0, 1], compile('(*timeout=1)a').search('a'.b, UTF_8, timeout: Float::INFINITY).range
  end
end
