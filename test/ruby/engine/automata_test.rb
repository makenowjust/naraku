# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'prefilter_test'

# The matchings by the automata of the programs (the Pike VM on the NFA, and
# the DFA) find the matches of the virtual machine: the searches from each
# byte of the string, the matchings from each byte, and the successive
# matches, also where a search begins in the middle of a character, on
# invalid characters, and with a DFA whose states are dropped often.
class EngineAutomataTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8

  CASES = [
    *EnginePrefilterTest::CASES,
    [UTF_8, '\bfoo\b', ['foo', 'éfoo', 'foo é', "a\xFFfoo", 'foofoo foo']],
    [UTF_8, '\Bo\B', %w[foo oéo]],
    [UTF_8, 'ab\Z', %W[ab\n ab ab\n\n ab\nx]],
    [UTF_8, 'ab$', %W[ab\n ab ab\nab]],
    [UTF_8, '$', ["a\n", "\n", '']],
    [UTF_8, '^$', ["\n\n", '', "a\n"]],
    [UTF_8, '(?m)a.b', ["a\nb", 'aéb', "a\xFFb"]],
    [UTF_8, '(?i)ss', %w[ß SS ſs sS]],
    [UTF_8, '(?i)ß+', %w[ssß SSS ßs]],
    [UTF_8, '[^a]', ["\xFF", "\xC3", 'é', 'a']],
    [UTF_8, '\x00', ["\x00", "\xFF", "a\x00"]],
    [UTF_8, '[\x00]b', ["\x00b", "\xFFb"]],
    [UTF_8, '(?:a|b?)+c', %w[abbc c ac xbc]],
    [UTF_8, '(?:a?b?)*c', %w[abc c bac]],
    [UTF_8, '(?:a{0,2}){2,3}c', %w[aaaaac aac c]],
    [UTF_8, '(a)|(b)', %w[ab ba x]],
    [UTF_8, '(a+)(b*)c', %w[aabbc ac abx]],
    [UTF_8, 'a\Kb', %w[ab aab b]],
    [UTF_8, 'x*', ['abc', '', 'xx']],
    [UTF_8, '\Gab', %w[abab xab]],
    [UTF_8, '(?=[a-c])\w+', %w[xbcy ab]],
    [UTF_8, '\w(?![a-c])', %w[abd ab]],
    [UTF_8, '\w+\b', ['héllo wörld', 'a1_ b']],
    [UTF_8, 'é+', ['ééé', "\xC3\xA9\xA9", "e\xCC\x81"]],
    [UTF_8, '[ぁ-ん]+|\p{Han}', %w[あいう漢字 カタカナ]],
    [UTF_8, '.*', ["ab\ncd", '']],
    [UTF_8, '(?m).*', ["ab\ncd", '']],
    [UTF_8, 'a.c|abd', %w[abd abc]],
    [UTF_8, '(?:ab|a)(?:bc|c)', %w[abc abbc]],
    [Naraku::Encoding::EUC_JP, "\xA4\xA2+", ["\xA4\xA2\xA4\xA2", "\xA2\xA4\xA2"]],
    [Naraku::Encoding::UTF_16LE, "a\x00+\x00", ["a\x00a\x00", "\x00a\x00"]],
    [Naraku::Encoding::ISO_8859_1, '\w+', ["caf\xE9 x", "\xE9t\xE9"]],
    [UTF_8, '(?<x>a|bc)\g<x>', %w[abc bca aa ab]],
    [UTF_8, '(?<d>\d+){0}\g<d>-\g<d>', %w[12-34 1- -2]],
  ].freeze

  ENGINES = %i[pike dfa].freeze

  def test_by_the_automata
    CASES.each do |enc, pattern, strings|
      vm = Naraku::Regexp.new(pattern.b, enc)
      vm.engine = :backtrack
      ENGINES.each do |engine|
        regexp = Naraku::Regexp.new(pattern.b, enc)
        regexp.engine = engine
        strings.each { compare(vm, regexp, enc, pattern, it.b, engine) }
      end
    end
  end

  # A DFA of so little memory that a search drops its states often, and may
  # give up (and run by the virtual machine).
  def test_by_a_small_dfa
    CASES.each do |enc, pattern, strings|
      vm = Naraku::Regexp.new(pattern.b, enc)
      vm.engine = :backtrack
      regexp = Naraku::Regexp.new(pattern.b, enc)
      regexp.engine = :dfa
      regexp.dfa_cache_size = 3072
      strings.each { compare(vm, regexp, enc, pattern, (it * 20).b, :dfa) }
    end
  end

  def test_has_automata
    %w[a+b (a|b)*c \bfoo$ (?i)straße a\Kb (?<x>a|b)\g<x>].each do |pattern|
      program = Naraku::Regexp.new(pattern.b, UTF_8).program
      assert_predicate program, :nfa?, pattern
      assert_predicate program, :dfa?, pattern
    end
    %w[(?=ab)a (a)\1 (?>a) (a*)* \X (?~a) (?<x>a\g<x>?b)].each do |pattern|
      refute_predicate Naraku::Regexp.new(pattern.b, UTF_8).program, :nfa?, pattern
    end
  end

  private

  def compare(vm, regexp, enc, pattern, bytes, engine)
    (0..bytes.bytesize).each do |pos|
      where = "/#{pattern}/ =~ #{bytes.inspect} at #{pos} (#{enc.name}, #{engine})"
      assert_equal [vm.search(bytes, enc, pos)&.to_a], [regexp.search(bytes, enc, pos)&.to_a], where
      assert_equal [vm.match_at(bytes, enc, pos)&.to_a], [regexp.match_at(bytes, enc, pos)&.to_a], "match #{where}"
    end
    assert_equal vm.matches(bytes, enc).map(&:to_a), regexp.matches(bytes, enc).map(&:to_a),
                 "the matches of /#{pattern}/ in #{bytes.inspect} (#{enc.name}, #{engine})"
  end
end
