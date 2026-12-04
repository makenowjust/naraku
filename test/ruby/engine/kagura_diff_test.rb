# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../../kagura/lib/kagura'

# Compares the matching of Naraku with Kagura, the reference implementation,
# on random patterns of the constructions the compiler has, and random
# strings: the search from each position, and the successive matches.
#
# `NARAKU_DIFF_COUNT` is the number of the patterns (by default 300), and
# `NARAKU_DIFF_SEED` the seed of the random numbers.
class EngineKaguraDiffTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  COUNT = Integer(ENV.fetch('NARAKU_DIFF_COUNT', '300'))
  SEED = Integer(ENV.fetch('NARAKU_DIFF_SEED', '20261205'))

  # The characters of the strings: ASCII, a newline, and characters of two
  # and three bytes in UTF-8.
  CHARS = %W[a b \n é あ].freeze

  ATOMS = [
    'a', 'b', 'あ', 'ab', '.', '[ab]', '[^a]', '[a-cé]', '\w', '\W', '\s', '\n', '\R',
    '^', '$', '\A', '\z', '\Z', '\G', '\b', '\B', '()'
  ].freeze

  QUANTIFIERS = ['*', '+', '?', '{0,2}', '{1,3}', '{2}', '{2,}'].freeze
  QUANTIFIER_KINDS = ['', '?', '+'].freeze

  # A random pattern (as its source) of `depth` levels of nesting at most.
  class PatternGenerator
    def initialize(random)
      @random = random
    end

    def pattern(depth = 3)
      alternatives = Array.new(@random.rand(1..2)) { concat(depth) }
      alternatives.join('|')
    end

    private

    def concat(depth)
      Array.new(@random.rand(0..3)) { item(depth) }.join
    end

    def item(depth)
      base = depth.positive? && @random.rand(3).zero? ? group(depth - 1) : ATOMS.sample(random: @random)
      return base unless @random.rand(3).zero?

      "#{base}#{QUANTIFIERS.sample(random: @random)}#{QUANTIFIER_KINDS.sample(random: @random)}"
    end

    def group(depth)
      open = ['(', '(?:', '(?>', '(?=', '(?!', '(?<=', '(?<!'].sample(random: @random)
      "#{open}#{pattern(depth)})"
    end
  end

  def test_random_patterns
    random = Random.new(SEED)
    generator = PatternGenerator.new(random)
    COUNT.times do
      source = generator.pattern
      strings = Array.new(4) { Array.new(random.rand(0..6)) { CHARS.sample(random:) }.join }
      compare(source, strings)
    end
  end

  private

  def compare(source, strings)
    kagura = regexp_or_error { Kagura::Regexp.new(source.b, UTF_8) }
    naraku = regexp_or_error { Naraku::Regexp.new(source.b, UTF_8) }
    if kagura.is_a?(Naraku::ParseError) || naraku.is_a?(Naraku::ParseError)
      assert_equal error_of(kagura), error_of(naraku), "the error of /#{source}/"
      return
    end

    strings.each do |string|
      bytes = string.b
      boundaries(bytes).each do |start|
        expected = kagura.search(bytes, UTF_8, start)&.to_a
        actual = naraku.search(bytes, UTF_8, start)&.to_a
        # In arrays, as either may be nil.
        assert_equal [expected], [actual], "/#{source}/ =~ #{string.inspect} at #{start}"
      end
      expected = kagura.matches(bytes, UTF_8).map(&:to_a)
      actual = naraku.matches(bytes, UTF_8).map(&:to_a)
      assert_equal expected, actual, "the matches of /#{source}/ in #{string.inspect}"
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
