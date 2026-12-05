# frozen_string_literal: true

require_relative '../test_helper'

# Checks the memo table of the matching: the matching with it from the
# beginning of each search is the same as without it, the backtracks that
# grow exponentially without it do not, and which programs keep it (take a
# linear time).
class EngineMemoTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8

  # Counted repetitions, whose locations out of the atomic groups and the
  # lookarounds record the most iterations left with which the matching
  # failed: from 0 and from a lower bound, without an upper bound, reluctant,
  # whose iterations may be empty, with alternations, one in another, in
  # atomic groups and lookarounds (whose locations keep a key for each
  # number), and before a back reference (whose locations depend on
  # groups).
  COUNTED = [
    '\A(?:a|ab){0,3}c',
    '\A(?:a|ab|b){2,4}c',
    '\A(?:a|ab){2,}c',
    '\A(?:a|ab|b){1,}?c',
    '\A(?:a?|b){2,5}c',
    '\A(?:a|ab){0,3}?c',
    '\A(?:a|ab|b){2,4}?b',
    '\A(?:a|b|bb){0,3}c',
    '\A(?:(?:a|b)?c?){1,4}d',
    '\A(?:(?:a|ab){0,2}b){1,3}c',
    '\A(?:(?:a|ab){1,3}b?){2,4}?c',
    '\A(?:(?:a|b){1,2}|c){0,4}d',
    '\A(?:(?:a|ab){2,3}|b){0,5}c',
    '(?>(?:a|ab){0,3})bc',
    '\A(?:(?>a|ab){1,3}b)*c',
    '\A(?:a|ab){1,3}(?>b|bc){0,2}c',
    '(?=(?:a|ab){1,3}c)\w',
    '(?<=(?:a|ab){0,3})c',
    '(?<!(?:a|b){2,3})c',
    '\A(?:(?!(?:a|b){2,3}c)\w){0,4}c',
    '\A(?:(a)|ab){0,3}c',
    '\A(?:(a)|b){0,3}\1',
  ].freeze

  # Patterns whose memo locations are in atomic groups and lookarounds, read
  # back references and conditions, and whose repetitions may be empty.
  PATTERNS = [
    '(?>(a|ab)(c|bcd))(d*)',
    '\A(?:(?>a|ab)b)*c',
    '\A(?:(?!(?:a|a)*c)a)*b',
    '\A(?:(?=(?:a|a)*b)a)*',
    '\A(?:(?>(?:a|a)*)b|a)*c',
    '(?>(?:a|aa)*)a',
    '(?>(?:a|aa)*?)b',
    '\A(?:(?>(?:x|xx)+y)|x)*z',
    '(?<=(?:a|a)*b)c',
    '(?<!(?:a|ab)*c)d',
    '\A(?>(?:(?>a|aa)|b)*)c',
    '\A(?:a(?=(?:b|bb)*c))*',
    '(?>(?:(?!b)a|a)*)b',
    '\A(?:(?:a|a)(?>b|bc)c)*d',
    '\A(?:a++|a)*b',
    '\A(?:(?:a|a)*+b|a)*c',
    '(?>(?:a|ab)(?:c|bc))*d',
    '\A(?:(?=((?:a|a)*)(b)?)a)*c',
    '\A(?:(?=(a|ab)(c|bc)?)\w)*d',
    '\A(?:(?=(a)|(b))\w)*',
    '\A(?:(?=((a)|(a))(b|))a)*(c)',
    '(?<=((?:a|a)*)b)c',
    '\A(?:(?=(?>(a)|(ab))(b))\w)*',
    '\A(?:(?=(?:(a)|(a))*b)a)*b',
    '(?<=(a|ab)(c|bc))d',
    '\A(?:(?<=(?:(a)|(b))*)\w)*c',
    '\A(?:(?=((?:(a)|a)*)(?:b|))a)*c',
    '\A(?:(?<=((?:a|a)*))a)*c',
    '\A(?:(?<=((?:(a)|a)*))\w)*c',
    '\A(?:(?=(a|a)*(?=(b|b)*c))\w)*',
    '\A(?:(?=((?:a|a)*)(?<=((?:a|a)*)))\w)*c',
    '(?<=((?:(a)|b)*?)c)\w',
    '(a|b)*\1',
    '(?:(a)|b)*(?(1)c|d)',
    '\A((?:a|a)*?)\1\1c',
    '(?:(a)|(b))*(?(1)\1|\2)c',
    '\A(?:(a)(?=\1)|a)*b',
    '(?<n>a)|(?<n>b)(?:c|d)*\k<n>',
    '\A(?:(?>(a)|ab)\1)*c',
    '\A(?:(?=(a+))\1b|a)*c',
    '(?i)(a|b)*\1',
    '(?<=(a|b)(?:c|d)*\1)e',
    '\A(?:((?:a|a)*)b\1)*c',
    '(?:()|a)*b',
    # The calls that do not recurse are expanded, with their memo locations.
    '(?<x>(?:a|a)*)b\g<x>c',
    '\A(?:\g<x>|a)*c(?<x>a|ab){0}',
    '\A(?=(?:\g<x>)*b)(?<x>a|a){0}',
    '(?<x>a|b)(?:c|d)*\g<x>\k<x>',
    *COUNTED,
  ].freeze

  STRINGS = ['', 'a', 'ab', 'aa', 'abc', 'abcd', 'aab', 'aaab', 'aaaa', 'aaaac', 'aaaaab', 'xxxxz', 'xxyxz', 'abcabcd',
             'aaaaaaaaaaaab', 'abcbcd', 'abcbcbcd', 'aaabaaac', 'ababababd', 'abba', 'aabaabc', 'acdce', 'bdbde',
             'aAbB', 'adcd', 'abac', 'bbaac', 'ababc', 'abababc', 'aabbc', 'cccd', 'abcabcabcd'].freeze

  # The programs with the optimizations, and those without them, whose
  # memo locations the optimizations may take away (`(?:a|a)` is `[a]`).
  VARIANTS = { '' => true, '_unoptimized' => false }.freeze

  PATTERNS.each_with_index do |source, i|
    VARIANTS.each do |suffix, optimize|
      define_method("test_same_with_memo_#{i}#{suffix}") do
        regexp = Naraku::Regexp.new(source.b, ENC, optimize:)
        STRINGS.each do |string|
          expected = search(regexp, string, :never)
          assert_equal expected, search(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, search(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
      end
    end
  end

  # Patterns for the successive matches: those above, those whose matching
  # depends on where it began (`\G`) or reads before the try, and those
  # whose next search reaches the keys of the end of the match again.
  SUCCESSIVE = [
    *PATTERNS, 'a*c|a', '\Ga|b', '\G(?:a|a)*b|a', '(?<=a|ab)b', '(?<=(?:a|a)*)b|a', '(?<!(?:a|ab)*c)a',
    '(?:a|a)*b|\Ga', '(?:a|a)*', 'a*', '(?:a|b)*?b'
  ].freeze

  SUCCESSIVE.each_with_index do |source, i|
    VARIANTS.each do |suffix, optimize|
      define_method("test_successive_matches_with_memo_#{i}#{suffix}") do
        regexp = Naraku::Regexp.new(source.b, ENC, optimize:)
        STRINGS.each do |string|
          expected = matches(regexp, string, :never)
          assert_equal expected, matches(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, matches(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
      end
    end
  end

  # The backtracks of these grow exponentially in the length without the
  # memo table, beyond the limit of the steps.
  EXPONENTIAL = [
    '\A(?:a|a)*b',
    '\A(?=(?:a|a)*b)',
    '\A(?!(?:a|a)*b)c',
    '\A(?:(?>a|a)(?:a|a))*b',
    '\A(?=((a|a)*)b)',
    '\A(?:(a|a)*)*\1b',
    '\A(?:(a)|a)*(?(1)b|c)',
    '\A(?:(a?)|(a?)|a)*c',
    '\A(?:a|a){0,1000}b',
    '\A(?:a|a){2,1000}b',
    '\A(?:(?:a|a){1,3}){0,100}b',
  ].freeze

  EXPONENTIAL.each_with_index do |source, i|
    VARIANTS.each do |suffix, optimize|
      define_method("test_exponential_#{i}#{suffix}") do
        regexp = Naraku::Regexp.new(source.b, ENC, optimize:)
        assert_equal :no_match, search(regexp, 'a' * 200, :auto), source
      end
    end
  end

  def test_linear_time
    {
      'a' => true, 'a*b' => true, '(a|b)*c' => true, '(?:a|a)*b' => true, '\A(?:(a)|b)*c' => true,
      '(?>a|ab)*c' => true, '(?=a|b)' => true, '(?=((?:a|a)*)b)' => true, '(?<=(a|b)c)d' => true,
      '(a|)*' => true, 'a{1,100}' => true, '(a)\1' => false, '(a)?(?(1)b|c)' => false, '(?<x>a|b\g<x>c)' => false,
      '(?~abc)' => false, '(?:a{0,30}){0,30}' => false, '(?:a|a){0,1000}' => true, '(?:a|ab){2,1000}c' => true
    }.each do |source, expected|
      VARIANTS.each_value { assert_equal expected, Naraku::Regexp.new(source.b, ENC, optimize: it).linear_time?, source }
    end
  end

  # The calls that do not recurse are expanded with the optimizations.
  def test_linear_time_with_calls
    { '(?<x>a|b)\g<x>' => true, '(?<x>(?:a|a)*){0}\g<x>b' => true, '(?<x>a)\g<x>\k<x+0>' => false }.each do |source, expected|
      assert_equal expected, Naraku::Regexp.new(source.b, ENC).linear_time?, source
      refute_predicate Naraku::Regexp.new(source.b, ENC, optimize: false), :linear_time?, source
    end
  end

  def test_exponential_with_calls
    regexp = Naraku::Regexp.new('\A(?:\g<x>)*b(?<x>a|a){0}'.b, ENC)
    assert_equal :no_match, search(regexp, 'a' * 200, :auto)
  end

  # The number of the iterations of a repetition with a large upper bound is
  # the iterations left, recorded as the most of them with which the
  # matching failed: the keys of a position are few, and the program keeps
  # the memo table. (With `:auto`, the matching without it may take the
  # steps up to their limit first: the countdown counts a key for each
  # number of the iterations.)
  def test_iterations_left
    VARIANTS.each_value do |optimize|
      regexp = Naraku::Regexp.new('\A(?:a|a){0,100000}b'.b, ENC, optimize:)
      assert_predicate regexp, :linear_time?
      assert_equal :no_match, search(regexp, 'a' * 20_000, :always)
    end
  end

  # The keys of a position of a dependency on the iterations left: one for each
  # number under the lower bound, and the bits of the most iterations left.
  # `{2,1000}` takes 2 + 10 keys in its iteration and 10 at its head (with
  # the optimizations, the first two iterations take a key each, and the
  # rest is `{0,998}`).
  def test_keys_of_the_iterations_left
    VARIANTS.each_value do |optimize|
      { 22 => true, 21 => false }.each do |max, expected|
        parser = Naraku::Parser.new(ENC, '\A(?:a|ab){2,1000}c'.b)
        program = Naraku::Compiler.compile(parser, parser.parse, ENC, optimize:, max_linear_memo_keys_per_char: max)
        assert_equal expected, program.linear_time?, "at most #{max} keys"
      end
    end
  end

  # Counted repetitions one after another, whose locations took a key for each
  # number of the iterations: 492 keys of a position, now 72.
  def test_linear_time_with_counted_repetitions
    source = "#{'(?:a|ab){0,40}(?:b|ba){0,40}' * 3}c"
    VARIANTS.each_value do |optimize|
      regexp = Naraku::Regexp.new(source.b, ENC, optimize:)
      assert_predicate regexp, :linear_time?
      assert_equal :no_match, search(regexp, 'ab' * 100, :auto)
    end
  end

  # The countdown before the matching of `:auto` uses the memo table counts a
  # dependency on the iterations left as a key for each number of the
  # iterations below the upper bound, as a dependency on the number of the
  # iterations is: the table takes fewer bits for them, but the matching
  # without it may reach a key with each. `{0,1000}` has a location at its
  # head, and one in its iteration without the optimizations (which make
  # `a|a` a set); with them, the first two iterations of `{2,1000}` are
  # locations without dependencies, and the rest is `{0,998}`. Each `{0,40}`
  # takes 40 keys at its two locations.
  def test_keys_of_the_countdown
    {
      '\A(?:a|a){0,1000}b' => [1000, 2000], '\A(?:a|ab){2,1000}c' => [1998, 2000],
      "#{'(?:a|ab){0,40}(?:b|ba){0,40}' * 3}c" => [480, 480]
    }.each do |source, keys|
      VARIANTS.each_value.zip(keys) do |optimize, expected|
        assert_equal expected, Naraku::Regexp.new(source.b, ENC, optimize:).program.memo_countdown_keys, source
      end
    end
  end

  def test_linear_time_by_the_keys_of_a_position
    parser = Naraku::Parser.new(ENC, '(?:a{0,30}){0,30}'.b)
    tree = parser.parse
    assert Naraku::Compiler.compile(parser, tree, ENC, max_linear_memo_keys_per_char: 1 << 20).linear_time?
  end

  # A pattern with an absence operator has no memo locations, even outside
  # the operator: the pattern with something else in its place has some.
  def test_no_memo_locations_with_absence
    { '(?:a|b)*(?~ab)c' => '(?:a|b)*c', '(?:a|b)*(?<=(?~ab))c' => '(?:a|b)*(?<=b)c' }.each do |source, without|
      VARIANTS.each_value do |optimize|
        assert_empty memo_locations(source, optimize), source
        refute_empty memo_locations(without, optimize), without
        refute_predicate Naraku::Regexp.new(source.b, ENC, optimize:), :linear_time?, source
      end
    end
  end

  # Without the memo table, the shortest match of an absence operator reads
  # X every way from each position: a runaway X takes the steps up to their
  # limit, read forward (in a lookahead) or backward. The patterns are in a
  # lookbehind, where Onigmo does not allow them: out of one, it does not
  # stop on them.
  def test_step_limit_in_absence
    ['(?<=(?=\A(?~(?:a|aa)*b)))', '(?<=\A(?~b(?:a|aa)*))\z'].each do |source|
      regexp = Naraku::Regexp.new(source.b, ENC)
      error = assert_raises(Naraku::Error, source) { search(regexp, 'a' * 60, :auto) }
      assert_match(/steps/, error.message, source)
    end
  end

  private

  # The memo locations of the program of `source` (see `Lowering#memo`).
  def memo_locations(source, optimize)
    parser = Naraku::Parser.new(ENC, source.b)
    tree = parser.parse
    ir = Naraku::Compiler.new(parser, ENC, optimize:).build(tree)
    Naraku::Compiler::Lowering.new(ir, optimize:).lower(ENC)[-3][0]
  end

  # The ranges and the captures of the successive matches of `string`, by
  # the virtual machine (the NFA and the DFA have no memo table).
  def matches(regexp, string, memo_mode)
    regexp.engine = :backtrack
    regexp.memo_mode = memo_mode
    regexp.matches(string, ENC).map { [it.range, it.captures] }
  end

  # The match of `string` (its range and its captures), or `:no_match`, by
  # the virtual machine.
  def search(regexp, string, memo_mode)
    regexp.engine = :backtrack
    regexp.memo_mode = memo_mode
    match = regexp.search(string, ENC)
    match ? [match.range, match.captures] : :no_match
  end
end
