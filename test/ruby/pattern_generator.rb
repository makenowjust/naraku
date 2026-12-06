# frozen_string_literal: true

# Random patterns of the constructions that the compiler has, for the
# comparison with Kagura (test/ruby/engine/kagura_diff_test.rb) and the tests of
# the translated compiler (kikyo/test/translated_test.rb).
#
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
