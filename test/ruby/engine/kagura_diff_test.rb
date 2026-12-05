# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../kagura/lib/kagura'

# Compares the matching of Naraku with Kagura, the reference implementation,
# on random patterns of the constructions the compiler has, and random
# strings: the search from each position, and the successive matches, with
# the program compiled with the optimizations and without them.
#
# `NARAKU_DIFF_COUNT` is the number of the patterns (by default 300), and
# `NARAKU_DIFF_SEED` the seed of the random numbers.
class EngineKaguraDiffTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  COUNT = Integer(ENV.fetch('NARAKU_DIFF_COUNT', '300'))
  SEED = Integer(ENV.fetch('NARAKU_DIFF_SEED', '20261205'))

  # The characters of the strings: ASCII, a newline, characters of two and
  # three bytes in UTF-8, those that fold to others (`ß` to `ss`, `ſ` and `S`
  # to `s`, `É` to `é`), a combining character (in a grapheme cluster with
  # the one before it), and an emoji with a modifier of the skin tone (a
  # sequence of `\p{RGI_Emoji}` with it).
  CHARS = %W[a b \n é あ s S ß ſ É \u0301 \u{1F44D} \u{1F3FB}].freeze

  ATOMS = [
    'a', 'b', 'あ', 'ab', '.', '[ab]', '[^a]', '[a-cé]', '\w', '\W', '\s', '\n', '\R',
    '^', '$', '\A', '\z', '\Z', '\G', '\b', '\B', '()',
    's', 'ss', 'ß', 'É', '[sß]', '[^ß]', '[a-zß]', '\p{Lu}', '\P{Ll}', '\K', '\X', '\y', '\Y',
    '[a-c--b]', '[\w~~[a-cß]]', '[\p{L}&&[^a]]', '[^[^s]]', '\p{RGI_Emoji}', '[\p{RGI_Emoji}a]', '[\u{1F44D}ss]'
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
  class PatternGenerator
    def initialize(random)
      @random = random
    end

    def pattern
      @named = @random.rand(2).zero?
      @groups = 0
      switches = @random.rand(3).zero? ? '(*grapheme_cluster_boundaries)' : ''
      switches += '(*string_escapes)(*class_sets)' if @random.rand(3).zero?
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

      @groups += 1 if (atom = ATOMS.sample(random: @random)) == '()' && !@named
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

  def test_nested_repetitions
    strings = ['', 'a', 'aa', 'aab', 'abab', 'aba', 'baab', 'abba']
    NESTED_REPETITIONS.each { |source| %i[always auto].each { compare(source, strings, it) } }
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
  end

  private

  def compare(source, strings, memo_mode)
    kagura = regexp_or_error { Kagura::Regexp.new(source.b, UTF_8) }
    narakus = [true, false].map { |optimize| regexp_or_error { Naraku::Regexp.new(source.b, UTF_8, optimize:) } }
    if kagura.is_a?(Naraku::ParseError) || narakus.any?(Naraku::ParseError)
      narakus.each { assert_equal error_of(kagura), error_of(it), "the error of /#{source}/" }
      return
    end

    narakus.each { it.memo_mode = memo_mode }
    strings.each { compare_on(source, kagura, narakus, it, memo_mode) }
  end

  def compare_on(source, kagura, narakus, string, memo_mode)
    bytes = string.b
    boundaries(bytes).each do |start|
      expected = kagura.search(bytes, UTF_8, start)&.to_a
      narakus.zip(%w[optimized unoptimized]).each do |naraku, kind|
        actual = naraku.search(bytes, UTF_8, start)&.to_a
        # In arrays, as either may be nil.
        assert_equal [expected], [actual], "/#{source}/ =~ #{string.inspect} at #{start} (memo #{memo_mode}, #{kind})"
      end
    end
    expected = kagura.matches(bytes, UTF_8).map(&:to_a)
    narakus.zip(%w[optimized unoptimized]).each do |naraku, kind|
      actual = naraku.matches(bytes, UTF_8).map(&:to_a)
      assert_equal expected, actual, "the matches of /#{source}/ in #{string.inspect} (memo #{memo_mode}, #{kind})"
    end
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
