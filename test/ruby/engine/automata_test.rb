# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'prefilter_test'

# The matchings by the automata of the programs (the Pike VM on the NFA, and
# the DFA) find the matches of the virtual machine: the searches from each
# byte of the string, the matchings from each byte, and the successive
# matches, also where a search begins in the middle of a character, on
# invalid characters, and with a DFA whose states are dropped often.
module EngineAutomataTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  EUC_JP = Naraku::Encoding::EUC_JP
  UTF_16LE = Naraku::Encoding::UTF_16LE

  # Where no thread is left, the automata go on to the next position that
  # the prefilter lets through: needles far apart, the match at the end of
  # the string, no match, threads that die before the next needle, the
  # patterns that begin with `.*` (tried once a line, or once), and the
  # characters of several bytes.
  JUMPS = [
    [UTF_8, 'needle', ["#{'x' * 30}needle", 'needl' * 6, "#{'-' * 20}needle#{'-' * 20}needle"]],
    [UTF_8, '(\w+)@(\w+)\.com', ["#{'a b ' * 8}x@y.com", 'a@b.co ' * 4, '@@ a@b.com', "#{'ab' * 12}@cd.com"]],
    [UTF_8, 'apple|banana|cherry', ["#{'-' * 30}cherry", 'ban' * 10, 'appl banan cherr apple']],
    [UTF_8, '\A(?:a|b)*c', ["#{'ab' * 10}c", 'ab' * 10, "x#{'ab' * 5}c"]],
    [UTF_8, '[a-z]*q', ['abc ' * 8, "#{'abc ' * 8}xq", 'q']],
    [UTF_8, '\w+ing\b', ["#{'run ' * 6}thing", "#{'ingot ' * 4}sing", 'ing']],
    [UTF_8, 'é+\z', ["#{'-' * 20}éé", "éé#{'-' * 20}", "#{'é-' * 10}é"]],
    [UTF_8, '^[a-z ]*ing$', ["a thing\nnot\nsing", "x\n" * 10, "#{'-' * 10}\nring"]],
    [UTF_8, '.*(?:foo|bar)', ["#{'-' * 20}\n#{'-' * 10}bar", "x\n" * 10, "foo\n#{'-' * 10}"]],
    [UTF_8, '(?m).*foo', ["ab\ncd\nfoo", "ab\ncd", "#{'-' * 20}foo-"]],
    [UTF_8, '\Gab|cd', ["ab#{'-' * 10}cd", "#{'-' * 10}ab", 'cdab']],
    [UTF_8, '漢字|かな', ["#{'あ' * 10}漢字", "#{'漢' * 5}#{'字' * 5}", "#{'-' * 10}かな#{'-' * 10}"]],
    [SHIFT_JIS, 'ab', ["#{"\x82a" * 10}ab", "\x82a" * 10, "#{"\x82\x61" * 8}b"]],
    [SHIFT_JIS, '[a-z]+@ex', ["#{"\x82a" * 8}b@ex", "\x82a@ex", "#{'-' * 10}ab@e"]],
    [EUC_JP, "\xA4\xA2\xA4\xA4", ["#{"\xA5\xA2" * 10}\xA4\xA2\xA4\xA4", "\xA2\xA4\xA2\xA4" * 5, "\xA4\xA2" * 10]],
    [UTF_16LE, "b\x00c\x00", ["#{"a\x00" * 10}b\x00c\x00", "\x00b\x00c" * 5, "#{"b\x00" * 10}c\x00"]],
  ].freeze

  # The threads of the Pike VM share their groups until one records a
  # position: nested groups, the groups of a loop that its iterations set
  # again (or leave as an earlier iteration set them), many threads at once
  # (each a way to split the string among the groups), `\K`, groups that the
  # NFA does not record, and the paths that record a group before or after
  # they split.
  CAPTURES = [
    [UTF_8, '((a)(b(c)?)+)+d', %w[abcbd ababcd abcabcd abd]],
    [UTF_8, '(?:(a)|(b))+c', %w[abac bac abc ab]],
    [UTF_8, '(?:(a)|b)*(c)', %w[abbc bac c]],
    [UTF_8, '((a)|b)*?c', %w[abac bac abc ab]],
    [UTF_8, '(a+?)(a*)b', %w[aaab ab aac]],
    [UTF_8, '((a+)|(b+))+c', ["#{'ab' * 10}c", 'aabbc', 'bbaa']],
    [UTF_8, '(?:x(\d+)y)*z', %w[x1yx22yz z x1yx2z]],
    [UTF_8, '(a|ab)(c|bcd)(d*)', %w[abcd abcbcd acd]],
    [UTF_8, '(a*)(a*)(a*)(a*)b', ["#{'a' * 12}b", 'a' * 12, "#{'a' * 6}xab"]],
    [UTF_8, '(\w*)(\w*)\s(\w+)', ['ab cd ef', 'a  b', "#{'x' * 15} y"]],
    [UTF_8, '(?:(a)|(a)|(a))*b', ["#{'a' * 10}b", 'aab', 'b']],
    [UTF_8, '(a)?(?:b\K(c)?)+d', %w[abcbd bd abcbcd]],
    [UTF_8, '(é+)(ü*)|(あ)', %w[éüé xééüü あé]],
    [UTF_8, '(a){0}b(c){0}', %w[ab b abc]],
    [UTF_8, '(?:x(a)|x(b)|x)+y', %w[xaxbxy xxbxay xay xy]],
    [UTF_8, '(a|b)(?:(c)|c(d))(e)?', %w[acde ace bcd bc]],
  ].freeze

  # The Pike VM reads the characters by the classes of the alphabet: ASCII
  # bytes, other characters (in a row in a range of the alphabet, and from
  # one range to another), sets under `i`, invalid characters, and the
  # encodings of several bytes.
  CLASSES = [
    [UTF_8, '[a-f]+[^a-f\s]+\d', ['abcxyz1 fedq9', 'ab1', "a\xFFb1", 'éa1']],
    [UTF_8, '[α-ω]+[а-я]*[ぁ-ん]', ['αβγабвあ', 'ωя', "α\xCEあ", 'ααааかあ']],
    [UTF_8, '(?i)[ǅσ]+ſ', %w[ǄǆΣςſ ǅS σſ σs]],
    # `K` (U+212A) folds to `k`.
    [UTF_8, '(?i)[k-mä]+x', %W[KkLäx \u212Ax Äx x]],
    [UTF_8, '\p{Han}+\p{Hiragana}', %w[漢字かな 字カ 𠀀あ]],
    [UTF_8, '[^\x00-\x7F]+', ["aé\xFFü", 'abc', '😀x']],
    *{ SHIFT_JIS => "\x82\x20", EUC_JP => "\xA4\x20", UTF_16LE => "\x00\xD8" }.flat_map do |enc, invalid|
      [['[ぁ-ん]+漢', %w[あいう漢 漢 かな字漢 あ]], ['(?i)[a-zα]+β', %w[ABαβ Β aΑβ]], ['[^a-z]+\d', %w[あ1 a1 漢字9]]]
        .map do |pattern, strings|
          strings = strings.map { it.encode(enc.name).b }
          [enc, pattern.encode(enc.name).b, [*strings, strings.first + invalid.b + strings.first]]
        end
    end,
  ].freeze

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
    [*CASES, *JUMPS, *CAPTURES, *CLASSES].each do |enc, pattern, strings|
      vm = new_regexp(pattern.b, enc)
      vm.engine = :backtrack
      ENGINES.each do |engine|
        regexp = new_regexp(pattern.b, enc)
        regexp.engine = engine
        strings.each { compare(vm, regexp, enc, pattern, it.b, engine) }
      end
    end
  end

  # A DFA of so little memory that a search drops its states often, and may
  # give up (and run by the virtual machine).
  def test_by_a_small_dfa
    CASES.each do |enc, pattern, strings|
      vm = new_regexp(pattern.b, enc)
      vm.engine = :backtrack
      regexp = new_regexp(pattern.b, enc)
      regexp.engine = :dfa
      regexp.dfa_cache_size = 3072
      strings.each { compare(vm, regexp, enc, pattern, (it * 20).b, :dfa) }
    end
  end

  def test_has_automata
    %w[a+b (a|b)*c \bfoo$ (?i)straße a\Kb (?<x>a|b)\g<x>].each do |pattern|
      program = new_regexp(pattern.b, UTF_8).program
      assert_predicate program, :nfa?, pattern
      assert_predicate program, :dfa?, pattern
    end
    %w[(?=ab)a (a)\1 (?>a) (a*)* \X (?~a) (?<x>a\g<x>?b)].each do |pattern|
      refute_predicate new_regexp(pattern.b, UTF_8).program, :nfa?, pattern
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

NarakuImplementations.test_classes(EngineAutomataTest)
