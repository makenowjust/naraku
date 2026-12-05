# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../kagura/lib/kagura'

# Compares the matching of Naraku with Kagura, the reference implementation,
# on random patterns of the constructions the compiler has, and random
# strings: the search from each position, and the successive matches, by the
# virtual machine with the program compiled with the optimizations and
# without them, by the engine that Naraku chooses, and by the NFA (the Pike
# VM) and by the DFA of the program if it has them.
#
# `NARAKU_DIFF_COUNT` is the number of the patterns (by default 300), and
# `NARAKU_DIFF_SEED` the seed of the random numbers.
#
# Kagura backtracks without a memo table, and may take an exponential time on
# a random pattern. The matchings of Kagura for a pattern are stopped after
# `NARAKU_DIFF_KAGURA_SECONDS` seconds (by default 5), by the timeouts of its
# searches; the pattern is then not compared, and the test tells the number of
# such patterns.
class EngineKaguraDiffTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  COUNT = Integer(ENV.fetch('NARAKU_DIFF_COUNT', '300'))
  SEED = Integer(ENV.fetch('NARAKU_DIFF_SEED', '20261205'))
  KAGURA_SECONDS = Float(ENV.fetch('NARAKU_DIFF_KAGURA_SECONDS', '5'))

  # The characters of the strings: ASCII, a newline, characters of two and
  # three bytes in UTF-8, those that fold to others (`ß` to `ss`, `ſ` and `S`
  # to `s`, `É` to `é`), a combining character (in a grapheme cluster with
  # the one before it), and an emoji with a modifier of the skin tone (a
  # sequence of `\p{RGI_Emoji}` with it).
  CHARS = %W[a b \n é あ s S ß ſ É \u0301 \u{1F44D} \u{1F3FB}].freeze

  # The characters of the strings of the patterns with strings: more of the
  # characters of the strings, and `ẞ`, whose case folding is `ss`.
  STRING_CHARS = %W[a a b b s S ß ẞ é É \u{1F44D} \u{1F3FB}].freeze

  ATOMS = [
    'a', 'b', 'あ', 'ab', '.', '[ab]', '[^a]', '[a-cé]', '\w', '\W', '\s', '\n', '\R',
    '^', '$', '\A', '\z', '\Z', '\G', '\b', '\B', '()',
    's', 'ss', 'ß', 'É', '[sß]', '[^ß]', '[a-zß]', '\p{Lu}', '\P{Ll}', '\K', '\X', '\y', '\Y',
    '[a-c--b]', '[\w~~[a-cß]]', '[\p{L}&&[^a]]', '[^[^s]]', '\p{RGI_Emoji}', '[\p{RGI_Emoji}a]', '[\u{1F44D}ss]'
  ].freeze

  # The classes with strings (`(*string_escapes)`): longer and shorter
  # strings of the same beginning, the empty string, strings that fold to
  # others under `i`, an emoji with its modifier, and the set operations on
  # strings (`--` and `~~` under `(*class_sets)`).
  STRING_ATOMS = [
    '[a\q{ab}]', '[\q{ab|b}]', '[\q{|a}]', '[a\q{}]', '[\q{}]', '[\q{ss}]', '[\u{61 62}s]', '\u{61 62}',
    '[\q{ab|abb|b}]', '[\q{ab|a}&&\q{ab}]', '[^\q{a|b}]', '[\q{ßa|é}]', '[\q{\u{1F44D 1F3FB}}a]',
    '[\q{ab|a|}--a]', '[\q{ab}~~\q{ab|b}]', '[[a\q{}]&&\q{|b}]'
  ].freeze

  QUANTIFIERS = ['*', '+', '?', '{0,2}', '{1,3}', '{2}', '{2,}'].freeze
  QUANTIFIER_KINDS = ['', '?', '+'].freeze

  # The levels of the back references and the conditions with a level.
  LEVELS = ['+0', '-1', '+1'].freeze

  # A random pattern (as its source) of `depth` levels of nesting at most.
  # The groups of a pattern are all named (`a`) or all numbered, and its
  # references, calls and conditions refer to the groups before them (and
  # calls also to the whole pattern). Some patterns make `\y` and `\Y` the
  # boundaries of the grapheme clusters, and some read the classes as sets of
  # sequences (`(*class_sets)`, with `(*string_escapes)` for the properties of
  # strings).
  #
  # With `strings`, the patterns are under `(*string_escapes)`, half of them
  # also under `(*class_sets)`, and have the classes with strings.
  class PatternGenerator
    def initialize(random, strings: false)
      @random = random
      @strings = strings
      @atoms = strings ? ATOMS + STRING_ATOMS : ATOMS
    end

    def pattern
      @named = @random.rand(2).zero?
      @groups = 0
      if @strings
        switches = '(*string_escapes)'
        switches += '(*class_sets)' if @random.rand(2).zero?
      else
        switches = @random.rand(3).zero? ? '(*grapheme_cluster_boundaries)' : ''
        switches += '(*string_escapes)(*class_sets)' if @random.rand(3).zero?
      end
      "#{switches}#{alternation(3)}"
    end

    private

    def alternation(depth)
      Array.new(@random.rand(1..2)) { concat(depth) }.join('|')
    end

    def concat(depth)
      Array.new(@random.rand(0..3)) { item(depth) }.join
    end

    def item(depth)
      base = depth.positive? && @random.rand(3).zero? ? group(depth - 1) : atom
      return base unless @random.rand(3).zero?

      "#{base}#{QUANTIFIERS.sample(random: @random)}#{QUANTIFIER_KINDS.sample(random: @random)}"
    end

    def atom
      return reference if @groups.positive? && @random.rand(4).zero?
      return '\g<0>' if @random.rand(30).zero?

      @groups += 1 if (atom = @atoms.sample(random: @random)) == '()' && !@named
      atom
    end

    def reference
      target = @named ? 'a' : @random.rand(1..@groups).to_s
      case @random.rand(7)
      when 0, 1 then "\\k<#{target}#{LEVELS.sample(random: @random)}>"
      when 2, 3 then "\\g<#{target}>"
      when 4 then '\g<0>'
      else @named ? '\k<a>' : "\\#{target}"
      end
    end

    def condition
      target = @named ? '<a>' : @random.rand(1..@groups).to_s
      level = @random.rand(3).zero? ? LEVELS.sample(random: @random) : ''
      target = target.sub('>', "#{level}>") if @named
      target = "<#{target}#{level}>" if !@named && !level.empty?
      "(?(#{target})"
    end

    def group(depth)
      opens = ['(?:', '(?>', '(?=', '(?!', '(?<=', '(?<!', '(?i:', '(?-i:', '(?~', @named ? '(?<a>' : '(']
      opens << condition if @groups.positive?
      open = opens.sample(random: @random)
      @groups += 1 if ['(', '(?<a>'].include?(open)
      "#{open}#{alternation(depth)})"
    end
  end

  # Repetitions of repetitions, some of which the compiler makes one
  # repetition.
  NESTED_REPETITIONS = [
    '\\A(?:a+)+b', '(?:a+)+', '(?:a+)*b', '(?:a+)?a', '(?:a+?)+?b', '(?:a+?)*?b', '(?:a+?)??b', '(?:(?:ab|a)+)+b',
    '(?:(?:a|ab)+)+$', '(?:(?:a+)+)+b', '(?:(a)+)+', '(?:a+)+?b', '(?:a+?)+b', '(?:a*)+b', '(?:\\Ka+)+', '(?:a+)++a',
    '(?>(?:a+)+)b', '(?:a+){2,}b', '(?:(?:a|b)+)*\\z', '(?:a+|b)+$'
  ].freeze

  # Counted repetitions, whose memo locations out of the atomic groups and the
  # lookarounds record the most iterations left with which they failed: from
  # 0 and from a lower bound, without an upper bound, reluctant, whose
  # iterations may be empty, one in another, in atomic groups and
  # lookarounds, and before a back reference.
  COUNTED_REPETITIONS = [
    '\\A(?:a|ab){0,3}c', '\\A(?:a|ab|b){2,4}c', '\\A(?:a|ab){2,}c', '\\A(?:a?|b){2,5}c', '(?:a|ab){0,3}?c',
    '\\A(?:a|ab|b){2,4}?b', '\\A(?:a|b|bb){0,3}c', '\\A(?:(?:a|ab){0,2}b){1,3}c', '\\A(?:(?:a|ab){1,3}b?){2,4}?c',
    '(?:(?:a|b){1,2}|c){0,4}d', '(?>(?:a|ab){0,3})bc', '(?:(?>a|ab){1,3}b)*c', '(?=(?:a|ab){1,3}c)\\w',
    '(?<=(?:a|ab){0,3})c', '(?<!(?:a|b){2,3})c', '(?:(a)|ab){0,3}c', '(?:(a)|b){0,3}\\1'
  ].freeze

  # The names of `\p{...}` and `\N{...}` written with escapes, whose errors
  # are at the names as written (in the classes, as the ends of the ranges,
  # and under `^`).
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

  # Half of the patterns record and read the memo table from the beginning
  # of each search (by another random, so that the patterns of a seed stay).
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

  # The patterns with the strings of classes, by other randoms, so that the
  # patterns of the test above stay.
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
    narakus = [true, false].map { |optimize| regexp_or_error { Naraku::Regexp.new(source.b, UTF_8, optimize:) } }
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
      regexp = Naraku::Regexp.new(source.b, UTF_8)
      next unless engine == :auto || regexp.program.public_send(engine == :pike ? :nfa? : :dfa?)

      regexp.engine = engine
      runs << [regexp, kind]
    end
    strings.zip(expected).each { |string, results| compare_on(source, runs, string, results, memo_mode) }
  end

  # The results of Kagura on each string (the searches from each boundary,
  # then the matches), or nil if they take more than `KAGURA_SECONDS` in all:
  # each search of Kagura has the time left as its timeout.
  def expected_of(kagura, strings)
    deadline = now + KAGURA_SECONDS
    strings.map do |string|
      bytes = string.b
      searches = boundaries(bytes).map { [it, kagura.search(bytes, UTF_8, it, timeout: time_left(deadline))&.to_a] }
      [searches, kagura.matches(bytes, UTF_8, timeout: time_left(deadline)).map(&:to_a)]
    end
  rescue Kagura::MatchTimeout
    nil
  end

  # The seconds left until `deadline`, or `Kagura::MatchTimeout` if none are
  # left.
  def time_left(deadline)
    left = deadline - now
    raise Kagura::MatchTimeout unless left.positive?

    left
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Compares the searches and the matches of each of `runs` (`[regexp,
  # kind]`) with the results of Kagura.
  def compare_on(source, runs, string, results, memo_mode)
    bytes = string.b
    searches, matches = results
    searches.each do |start, expected|
      runs.each do |naraku, kind|
        actual = naraku.search(bytes, UTF_8, start)&.to_a
        # In arrays, as either may be nil.
        assert_equal [expected], [actual], "/#{source}/ =~ #{string.inspect} at #{start} (memo #{memo_mode}, #{kind})"
      end
    end
    runs.each do |naraku, kind|
      actual = naraku.matches(bytes, UTF_8).map(&:to_a)
      assert_equal matches, actual, "the matches of /#{source}/ in #{string.inspect} (memo #{memo_mode}, #{kind})"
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

  def error_of(value) = value.is_a?(Naraku::ParseError) ? [value.error_code, value.offset, value.length] : :compiled

  def boundaries(bytes)
    positions = [0]
    pos = 0
    while pos < bytes.bytesize
      _, len, = UTF_8.next_char(bytes.byteslice(pos, bytes.bytesize - pos))
      pos += len
      positions << pos
    end
    positions
  end
end
