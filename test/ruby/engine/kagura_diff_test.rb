# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../pattern_generator'
require_relative '../../../kagura/lib/kagura'

# Kagura may take an exponential time on a random pattern: a pattern on which
# it takes more than `NARAKU_DIFF_KAGURA_SECONDS` is not compared.
module EngineKaguraDiffTest
  include NarakuImplementations
  include NarakuRangeCheck

  UTF_8 = Naraku::Encoding::UTF_8

  COUNT = Integer(ENV.fetch('NARAKU_DIFF_COUNT', '300'))
  SEED = Integer(ENV.fetch('NARAKU_DIFF_SEED', '20261205'))
  KAGURA_SECONDS = Float(ENV.fetch('NARAKU_DIFF_KAGURA_SECONDS', '5'))

  CHARS = %W[a b \n é あ s S ß ſ É \u0301 \u{1F44D} \u{1F3FB}].freeze

  STRING_CHARS = %W[a a b b s S ß ẞ é É \u{1F44D} \u{1F3FB}].freeze

  NESTED_REPETITIONS = [
    '\\A(?:a+)+b', '(?:a+)+', '(?:a+)*b', '(?:a+)?a', '(?:a+?)+?b', '(?:a+?)*?b', '(?:a+?)??b', '(?:(?:ab|a)+)+b',
    '(?:(?:a|ab)+)+$', '(?:(?:a+)+)+b', '(?:(a)+)+', '(?:a+)+?b', '(?:a+?)+b', '(?:a*)+b', '(?:\\Ka+)+', '(?:a+)++a',
    '(?>(?:a+)+)b', '(?:a+){2,}b', '(?:(?:a|b)+)*\\z', '(?:a+|b)+$'
  ].freeze

  COUNTED_REPETITIONS = [
    '\\A(?:a|ab){0,3}c', '\\A(?:a|ab|b){2,4}c', '\\A(?:a|ab){2,}c', '\\A(?:a?|b){2,5}c', '(?:a|ab){0,3}?c',
    '\\A(?:a|ab|b){2,4}?b', '\\A(?:a|b|bb){0,3}c', '\\A(?:(?:a|ab){0,2}b){1,3}c', '\\A(?:(?:a|ab){1,3}b?){2,4}?c',
    '(?:(?:a|b){1,2}|c){0,4}d', '(?>(?:a|ab){0,3})bc', '(?:(?>a|ab){1,3}b)*c', '(?=(?:a|ab){1,3}c)\\w',
    '(?<=(?:a|ab){0,3})c', '(?<!(?:a|b){2,3})c', '(?:(a)|ab){0,3}c', '(?:(a)|b){0,3}\\1'
  ].freeze

  ESCAPED_NAMES = [
    '\p{\x4c\x75}', '\p{\x58\x58}', '[a\p{^\x58\x58}]', '\P{\x4c\x75}a\p{\u{58 58}}',
    '(*string_escapes)[\p{R\x47I_Emoji}]', '(*character_names)\N{\x58\x58}', '(*character_names)[a-\N{\x58}]'
  ].freeze

  def setup
    @slow_patterns = []
  end

  def test_nested_repetitions
    strings = ['', 'a', 'aa', 'aab', 'abab', 'aba', 'baab', 'abba']
    NESTED_REPETITIONS.each { |source| %i[always auto].each { compare(source, strings, it) } }
    tell_slow_patterns
  end

  def test_counted_repetitions
    strings = ['', 'a', 'ab', 'abc', 'aabc', 'ababc', 'abbc', 'bcd', 'aabbd', 'aba', 'bbaac']
    COUNTED_REPETITIONS.each { |source| %i[always auto].each { compare(source, strings, it) } }
    tell_slow_patterns
  end

  def test_escaped_names
    ESCAPED_NAMES.each { compare(it, ['', 'aA'], :auto) }
  end

  # Another random for the memo modes, so that the patterns of a seed stay.
  def test_random_patterns
    random = Random.new(SEED)
    memo_random = Random.new(SEED + 1)
    generator = PatternGenerator.new(random)
    COUNT.times do
      source = generator.pattern
      strings = Array.new(4) { Array.new(random.rand(0..6)) { CHARS.sample(random:) }.join }
      compare(source, strings, memo_random.rand(2).zero? ? :always : :auto)
    end
    tell_slow_patterns
  end

  # Other randoms, so that the patterns of the test above stay.
  def test_random_patterns_with_strings
    random = Random.new(SEED + 2)
    memo_random = Random.new(SEED + 3)
    generator = PatternGenerator.new(random, strings: true)
    COUNT.times do
      source = generator.pattern
      strings = Array.new(4) { Array.new(random.rand(0..6)) { STRING_CHARS.sample(random:) }.join }
      compare(source, strings, memo_random.rand(2).zero? ? :always : :auto)
    end
    tell_slow_patterns
  end

  private

  def compare(source, strings, memo_mode)
    kagura = regexp_or_error { Kagura::Regexp.new(source.b, UTF_8) }
    narakus = [true, false].map { |optimize| regexp_or_error { new_regexp(source.b, UTF_8, optimize:).tap { it.program(UTF_8) } } }
    if kagura.is_a?(Naraku::ParseError) || narakus.any?(Naraku::ParseError)
      narakus.each { assert_equal error_of(kagura), error_of(it), "the error of /#{source}/" }
      return
    end

    expected = expected_of(kagura, strings)
    unless expected
      @slow_patterns << source
      return
    end

    narakus.each do |naraku|
      naraku.memo_mode = memo_mode
      naraku.engine = :backtrack
    end
    runs = narakus.zip(%w[optimized unoptimized])
    { auto: 'by the engine chosen', pike: 'by the NFA', dfa: 'by the DFA' }.each do |engine, kind|
      regexp = new_regexp(source.b, UTF_8)
      next unless engine == :auto || regexp.program.public_send(engine == :pike ? :nfa? : :dfa?)

      regexp.engine = engine
      runs << [regexp, kind]
    end
    strings.zip(expected).each { |string, results| compare_on(source, runs, string, results, memo_mode) }
  end

  # Nil if Kagura takes more than `KAGURA_SECONDS` in all.
  def expected_of(kagura, strings)
    deadline = now + KAGURA_SECONDS
    strings.map do |string|
      bytes = string.b
      searches = boundaries(bytes).flat_map do |start|
        %i[forward backward].map do |direction|
          [start, direction, kagura.search(bytes, UTF_8, start, direction:, timeout: time_left(deadline))&.to_a]
        end
      end
      [searches, kagura.matches(bytes, UTF_8, timeout: time_left(deadline)).map(&:to_a)]
    end
  rescue Kagura::MatchTimeout
    nil
  end

  def time_left(deadline)
    left = deadline - now
    raise Kagura::MatchTimeout unless left.positive?

    left
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def compare_on(source, runs, string, results, memo_mode)
    bytes = string.b
    searches, matches = results
    searches.each do |start, direction, expected|
      runs.each do |naraku, kind|
        actual = naraku.search(bytes, UTF_8, start, direction:)&.to_a
        where = "/#{source}/ =~ #{string.inspect} at #{start} #{direction} (memo #{memo_mode}, #{kind})"
        assert_ranges_ordered(actual, where) if actual
        # In arrays, as either may be nil.
        assert_equal [expected], [actual], where
        assert_equal !expected.nil?, naraku.match?(bytes, UTF_8, start), "#{where} by match?" if direction == :forward
      end
    end
    runs.each do |naraku, kind|
      actual = naraku.matches(bytes, UTF_8).map(&:to_a)
      where = "the matches of /#{source}/ in #{string.inspect} (memo #{memo_mode}, #{kind})"
      actual.each { assert_ranges_ordered(it, where) }
      assert_equal matches, actual, where
    end
  end

  def tell_slow_patterns
    return if @slow_patterns.empty?

    warn "#{name}: #{@slow_patterns.size} patterns not compared, as Kagura took more than #{KAGURA_SECONDS} s:"
    @slow_patterns.each { warn "  /#{it}/" }
  end

  def regexp_or_error
    yield
  rescue Naraku::ParseError => e
    e
  end

  def error_of(value) = value.is_a?(Naraku::ParseError) ? [value.code, value.offset, value.length] : :compiled

  def boundaries(bytes)
    positions = [0]
    pos = 0
    while pos < bytes.bytesize
      pos += UTF_8.scheme.next(bytes.byteslice(pos, bytes.bytesize - pos)).len
      positions << pos
    end
    positions
  end
end

NarakuImplementations.test_classes(EngineKaguraDiffTest)
