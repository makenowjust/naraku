# frozen_string_literal: true

require_relative '../test_helper'

# Checks the memo table of the matching: the matching with it from the
# beginning of each search is the same as without it, the backtracks that
# grow exponentially without it do not, where its locations are, and which
# programs keep it (those memoized so that `linear_time?` is true).
module EngineMemoTest
  include NarakuImplementations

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
    # Merges whose blocks begin in atomic groups and lookarounds that they
    # leave (the joins of alternations, the exits of counted repetitions),
    # and merges before back references.
    '(?>a|ab)(?:c|bc)d', '\A(?:(?>a|ab)c|a)*d', '(?>(?:a|ab){0,3})(?:b|c)', '(?=a|ab)(?:a|ab)c',
    '(?=(?:a|ab){1,3})\w', '\A(?:(?=(a|ab))\w)*c', '(?<=a|ab)(?:b|c)', '\A(?:(?!a|ab)\w)*c', '(a|ab)(?:c|bc)\1',
    '\A(?:(a)|b)(?:c|d)*\1', '\A(?:a|ab){1,3}(?=b|c)', '\A(?:(?:a|ab)(?=c|bc))*\w*d',
    *COUNTED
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
        regexp = new_regexp(source.b, ENC, optimize:)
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
        regexp = new_regexp(source.b, ENC, optimize:)
        STRINGS.each do |string|
          expected = matches(regexp, string, :never)
          assert_equal expected, matches(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, matches(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
      end
    end
  end

  # The backtracks of these grow exponentially in the length without the
  # memo table, beyond the timeout of the tests.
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

  # The checks of the empty iterations compare the groups that the iterations
  # set with their values when the iterations at the position began, which
  # may be those at a memo location: the first iteration of a repetition
  # after it, or the next one of a repetition around it. In a lookaround, a
  # group may have been set ahead of the position (behind it, in a
  # lookbehind) by the matching before; an iteration of `(?:()|b){0,2}` from
  # where the group is that empty range ends the repetition, and then the
  # record of the lookaround had the groups of another value. Out of the
  # lookarounds, the same shapes and those whose groups are empty at a
  # location, or entered there.
  COMPARED_GROUPS = {
    '\A(?:(?=(?:()|b){0,2}(?<=b))c?){0,2}' => %w[b bb bc],
    '\A(?:(?:(?=(?:()|b){0,2}(?<=b))c?){0,2}d?){0,2}' => %w[b bd],
    '\A(?:(?=(?:()|b){0,2}(?<=b))(c)?){0,2}' => %w[b bc],
    '\A(?:(?=(?:(?=(?:()|b){0,2}(?<=b))c?){0,2}(\w)?)d?){0,2}' => %w[b bd],
    '\A(?:(?=(?:()|b)*(?<=b))c?){0,2}' => %w[b bb],
    '\Ab(?:(?<=(?=b)(?:()|b){0,2})c?){0,2}' => %w[b bc],
    'b(?:(?<=(?=b)(?:()|b){0,2})c?){0,2}' => %w[b ab bc],
    '\A(?:(?:()|b){0,2}c?){0,2}\z' => %w[b bc bcb cc],
    '\A(?:()|)(?:()|b){0,2}c?' => %w[b bb c],
    '\A(?:(?:(?:()|b){0,2}){0,2}c?){0,2}' => %w[b bcb],
    '\A(?:(a*)b?)*c' => %w[c abc aabbc],
    '\A(?>(?:()|b){0,2})c?' => %w[b c],
    '\A(?:|\g<x>)(?:\g<x>|b){0,3}\z(?<x>){0}' => %w[b bbb bbbb],
    '\A(?:\g<x>|)(?:\g<x>|b){0,3}\z(?<x>){0}' => %w[b bbb bbbb],
  }.freeze

  def test_groups_compared_by_the_checks_of_empty_iterations
    COMPARED_GROUPS.each do |source, strings|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        strings.each do |string|
          expected = search(regexp, string, :never)
          assert_equal expected, search(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, search(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
      end
    end
    regexp = new_regexp('\A(?:(?=(?:()|b){0,2}(?<=b))c?){0,2}'.b, ENC)
    assert_equal [[0, 0], [nil, [1, 1]]], search(regexp, 'b', :always)
  end

  # The keys of a location depend on whether each group that the checks of
  # the empty iterations after it may compare is empty at the position, if
  # the group is set only out of the lookarounds, or on its value; not on the
  # groups set in a negative lookaround, after which they are as before.
  def test_dependencies_on_the_groups_compared
    group_empty = Naraku::Compiler::MemoLocations::GROUP_EMPTY
    group = Naraku::Compiler::MemoLocations::GROUP
    {
      '\A(?:()|b)*c' => [[group_empty, 1, 2]], '(a*)*b' => [[group_empty, 1, 2]],
      '\A(?:(?=())|b?)*c' => [[group, 1, 0]], '(?:(?!(a))b?)*c' => [], '\A(?:a|b?)*c' => []
    }.each do |source, expected|
      VARIANTS.each_value do |optimize|
        deps = memo_deps(source, optimize).select { [group, group_empty].include?(it[0]) }
        assert_equal expected, deps.uniq, "#{source} (optimize: #{optimize})"
      end
    end
  end

  # A condition without a level reads whether a group is set: the keys
  # depend on a bit for each group it tests (if not on its value), as it was
  # at the location, unless the matching from the location entered the group
  # before the condition. A bit for each group of a name: in
  # `(?<n>c(?(<n>)x|y))`, entered, the condition tests whether one of the
  # other groups of the name is set, and in the second iteration on "cycx",
  # the first one set the group 2 (not the group 1, which the matching tried
  # first).
  CONDITIONS = {
    '(a)?(?(1)b|c)' => %w[ab ac b c],
    '\A(?:(a)|a)*(?(1)b|c)' => %w[aab aac ab c],
    '\A(a)?(?:(?(1)a|a)|a)*b' => %w[aab aaa b],
    '\A(?:(?(1)a|b)(a)?)*c' => %w[bac baac bc babac c],
    '\A(?:(?<n>c(?(<n>)x|y))|(?<n>cy)|(?<n>b))*\z' => %w[cycx cy cxcy bcx],
    '\A(?:()|b)*(?(1)c|d)' => %w[c d bc bd],
    '(?=(a)?)(?:(?(1)a|b)|c)*d' => %w[aad bbd ad cd],
    '\A(?:(?=(a))|b?)*(?(1)a|c)' => %w[a ba bc c],
    '\A(?:(a)|b)(?:(?(1)c|d)|e)*f' => %w[acef bdef acdf bcf],
    '\A(?:(a)?(?:b|bb)(?(1)c|d))*e' => %w[abce bde abbcbde abbde],
  }.freeze

  def test_conditions
    CONDITIONS.each do |source, strings|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        strings.each do |string|
          expected = search(regexp, string, :never)
          assert_equal expected, search(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, search(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
      end
    end
    regexp = new_regexp('\A(?:(?<n>c(?(<n>)x|y))|(?<n>cy)|(?<n>b))*\z'.b, ENC)
    assert_equal [[0, 4], [nil, [2, 4], [0, 2], nil]], search(regexp, 'cycx', :always)
  end

  # The keys depend on whether each group a condition tests is set, on its
  # value if a back reference reads it, and on both a bit of whether it is
  # set and one of whether it is empty if the checks of the empty iterations
  # compare it.
  def test_dependencies_on_the_groups_tested
    kinds = Naraku::Compiler::MemoLocations
    group_kinds = [kinds::GROUP, kinds::GROUP_EMPTY, kinds::GROUP_SET]
    {
      '\A(a)?(?:b|bc)(?(1)d|e)' => [[kinds::GROUP_SET, 1, 2]],
      '\A(a)?(?:b|bc)(?(1)\1|e)' => [[kinds::GROUP, 1, 0]],
      '\A(?:()|b)*(?(1)c|d)' => [[kinds::GROUP_EMPTY, 1, 2], [kinds::GROUP_SET, 1, 2]],
    }.each do |source, expected|
      VARIANTS.each_value do |optimize|
        deps = memo_deps(source, optimize).select { group_kinds.include?(it[0]) }
        assert_equal expected.sort, deps.uniq.sort, "#{source} (optimize: #{optimize})"
      end
    end
  end

  # A bit of a group compared doubles the keys of each location that depends
  # on it: those of a position count against the limit within which the
  # compiler memoizes a program so that `linear_time?` is true.
  def test_linear_time_by_the_bits_of_the_groups_compared
    { 6 => [449, true], 7 => [1025, false] }.each do |n, (keys, expected)|
      program = new_regexp("\\A(?:#{'(a?)' * n})*b".b, ENC).program
      assert_equal keys, program.memo_all_keys, "#{n} groups"
      assert_equal expected, program.linear_time?, "#{n} groups"
    end
  end

  EXPONENTIAL.each_with_index do |source, i|
    VARIANTS.each do |suffix, optimize|
      define_method("test_exponential_#{i}#{suffix}") do
        regexp = new_regexp(source.b, ENC, optimize:)
        assert_equal :no_match, search(regexp, 'a' * 200, :auto), source
      end
    end
  end

  def test_linear_time
    {
      'a' => true, 'a*b' => true, '(a|b)*c' => true, '(?:a|a)*b' => true, '\A(?:(a)|b)*c' => true,
      '(?>a|ab)*c' => true, '(?=a|b)' => true, '(?=((?:a|a)*)b)' => true, '(?<=(a|b)c)d' => true,
      '(a|)*' => true, 'a{1,100}' => true, '(a)\1' => false, '(a)?(?(1)b|c)' => true, '(?<x>a|b\g<x>c)' => false,
      '(?<n>a)|(?<n>b)(?(<n>)c|d)' => true, '(a)?(?(1)\1|c)' => false,
      '(?~abc)' => false, '(?:a{0,30}){0,30}' => true, '(?:a{0,45}){0,45}' => false, '(?:a|a){0,1000}' => true,
      '(?:a|ab){2,1000}c' => true,
      # The groups that the checks of the empty iterations compare: by a bit
      # out of the lookarounds, by their values in them.
      '(a*)*b' => true, '(?:(a)|b?)*c' => true, '(?:(?!(a))b?)*c' => true, '(?=(a))*' => false,
      '\A(?:(?=(?:()|b){0,2}(?<=b))c?){0,2}' => false
    }.each do |source, expected|
      VARIANTS.each_value { assert_equal expected, new_regexp(source.b, ENC, optimize: it).linear_time?, source }
    end
  end

  # The calls that do not recurse are expanded with the optimizations.
  def test_linear_time_with_calls
    { '(?<x>a|b)\g<x>' => true, '(?<x>(?:a|a)*){0}\g<x>b' => true, '(?<x>a)\g<x>\k<x+0>' => false }.each do |source, expected|
      assert_equal expected, new_regexp(source.b, ENC).linear_time?, source
      refute_predicate new_regexp(source.b, ENC, optimize: false), :linear_time?, source
    end
  end

  def test_exponential_with_calls
    regexp = new_regexp('\A(?:\g<x>)*b(?<x>a|a){0}'.b, ENC)
    assert_equal :no_match, search(regexp, 'a' * 200, :auto)
  end

  # The number of the iterations of a repetition with a large upper bound is
  # the iterations left, recorded as the most of them with which the
  # matching failed: the keys of a position are few, and the program keeps
  # the memo table. (With `:auto`, the matching without it may run until the
  # timeout of the tests first: the countdown counts a key for each number
  # of the iterations.)
  def test_iterations_left
    VARIANTS.each_value do |optimize|
      regexp = new_regexp('\A(?:a|a){0,100000}b'.b, ENC, optimize:)
      assert_predicate regexp, :linear_time?
      assert_equal :no_match, search(regexp, 'a' * 20_000, :always)
    end
  end

  # The largest upper bound that the host may allow (`max_interval_bound` of
  # `UINT32_MAX`) is an upper bound in the program, not none, and the
  # iterations left below it are recorded as the others.
  def test_largest_upper_bound
    largest = 0xFFFF_FFFF
    repeats = { "a{#{largest}}" => [[largest, largest]], "a{0,#{largest}}" => [[0, largest]],
                "a{#{largest},}" => [[largest, nil]] }
    VARIANTS.each_value do |optimize|
      repeats.each do |source, expected|
        regexp = new_regexp(source.b, ENC, optimize:, limits: Naraku::PatternLimits.new(max_interval_bound: largest))
        assert_equal expected, regexp.program.repeats, source
      end
      regexp = new_regexp("\\A(?:a|a){0,#{largest}}b".b, ENC, optimize:, limits: Naraku::PatternLimits.new(max_interval_bound: largest))
      assert_predicate regexp, :linear_time?
      assert_equal :no_match, search(regexp, 'a' * 2000, :always)
    end
  end

  # The keys of a position of a dependency on the iterations left: one for each
  # number under the lower bound, and the bits of the most iterations left.
  # `{2,1000}` takes 2 + 10 keys at the join of its iteration, 10 at its
  # head and one at its exit (with the optimizations, the joins of the first
  # two iterations take a key each, and the rest is `{0,998}`).
  def test_keys_of_the_iterations_left
    VARIANTS.each_value do |optimize|
      { 23 => true, 22 => false }.each do |max, expected|
        source = '\A(?:a|ab){2,1000}c'.b
        program = compile_tree(source, Naraku.parse(source, ENC), ENC, optimize:, max_linear_memo_keys_per_char: max)
        assert_equal expected, program.linear_time?, "at most #{max} keys"
      end
    end
  end

  # Counted repetitions one after another, whose locations took a key for each
  # number of the iterations: 492 keys of a position, now 78.
  def test_linear_time_with_counted_repetitions
    source = "#{'(?:a|ab){0,40}(?:b|ba){0,40}' * 3}c"
    VARIANTS.each_value do |optimize|
      regexp = new_regexp(source.b, ENC, optimize:)
      assert_predicate regexp, :linear_time?
      assert_equal :no_match, search(regexp, 'ab' * 100, :auto)
    end
  end

  # The countdown before the matching of `:auto` uses the memo table counts a
  # dependency on the iterations left as a key for each number of the
  # iterations below the upper bound, as a dependency on the number of the
  # iterations is: the table takes fewer bits for them, but the matching
  # without it may reach a key with each. `{0,1000}` has a location at its
  # head and one at its exit, and one at the join of its iteration without
  # the optimizations (which make `a|a` a set); with them, the joins of the
  # first two iterations of `{2,1000}` are locations without dependencies,
  # and the rest is `{0,998}`. Each `{0,40}` takes 40 keys at its head and
  # at its join, and one at its exit.
  def test_keys_of_the_countdown
    {
      '\A(?:a|a){0,1000}b' => [1001, 2001], '\A(?:a|ab){2,1000}c' => [1999, 2001],
      "#{'(?:a|ab){0,40}(?:b|ba){0,40}' * 3}c" => [486, 486]
    }.each do |source, keys|
      VARIANTS.each_value.zip(keys) do |optimize, expected|
        assert_equal expected, new_regexp(source.b, ENC, optimize:).program.memo_countdown_keys, source
      end
    end
  end

  # The memo locations are where the ways of the matching meet, by the
  # instructions there (with the optimizations, and without them): the joins
  # of the alternations, but those from which the matching cannot fail; the
  # heads of the loops, at their instructions, with the joins that only go to
  # them; and the exits of the counted repetitions with an upper bound above
  # the lower one, or whose iterations may be empty. Not the choices of the
  # alternations, nor the heads of the repetitions with the same bounds.
  MERGES = {
    '\A(?:ab|cd)e' => [%i[memo], %i[memo]],
    '\A(?:ab|cd)' => [[], []],
    'ab|cd' => [[], []],
    '\A(?:ab|cd)(?:ef|gh)i' => [%i[memo memo], %i[memo memo]],
    '(?>ab|a)c' => [%i[memo], %i[memo]],
    '(?=ab|a)c' => [%i[memo], %i[memo]],
    '(?!ab|a)c' => [%i[memo], %i[memo]],
    '\A(?:ab|cd)*e' => [%i[loop_peek], %i[repeat_greedy memo]],
    '\A(?:ab|cd)*?e' => [%i[memo], %i[repeat_lazy memo]],
    '\A(?:ab|cd)+e' => [%i[loop_peek], %i[repeat_greedy memo]],
    '\A(?:ab|cd)[a-z]*e' => [%i[loop_set], %i[repeat_greedy]],
    '\A(?:a|ab)?b' => [%i[memo], %i[repeat_greedy memo memo]],
    '\A(?:ab|cd){0,7}e' => [%i[repeat_greedy memo memo], %i[repeat_greedy memo memo]],
    '\A(?:ab|cd){3}e' => [%i[memo memo memo], %i[memo]],
    '\A(?:(?:ab|cd)?)*e' => [%i[repeat_greedy memo memo], %i[repeat_greedy repeat_greedy memo memo memo]],
  }.freeze

  def test_memo_locations_at_merges
    MERGES.each do |source, expected|
      VARIANTS.each_value.zip(expected) do |optimize, names|
        assert_equal names, location_insns(source, optimize), "#{source} (optimize: #{optimize})"
      end
    end
  end

  # With the memo table, the matchings of the patterns whose backtracks grow
  # exponentially without it visit the memo locations as many times as the
  # length of the string, up to a factor: on twice the length, at most twice
  # the visits beyond those of the half.
  LINEAR_VISITS = [
    '\A(?:a|a)*b', '\A(?:a|aa)*b', '\A(?:a*)*b', '\A(?:(?:a|a)*)*b', '\A(?:a|a){0,1000}b', '\A(?:a|a){2,1000}b',
    '\A(?:(?>a|a)(?:a|a))*b', '\A(?=(?:a|a)*b)', '\A(?:a|a)*[ab]*c', '\A(?:aa|a)*[ab]*c', '\A(a*)*b',
    '\A(?:(a?)|a)*b', '\A(a)?(?:(?(1)a|a)|a)*b', '\A(?:(a)|a)*(?(1)b|c)', '\A(?:(a)?(?:(?(1)a|aa)|a))*b'
  ].freeze

  def test_linear_visits
    LINEAR_VISITS.each do |source|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        assert_predicate regexp, :linear_time?, source
        visits = [20, 40, 80].map do |n|
          assert_equal :no_match, search(regexp, 'a' * n, :always), source
          regexp.program(ENC).memo_visits
        end
        assert_predicate visits[0], :positive?, source
        assert_operator visits[2] - visits[1], :<=, 2 * (visits[1] - visits[0]), "#{source}: #{visits}"
      end
    end
  end

  # A program is memoized so that `linear_time?` is true with at most 512
  # keys of a position (64 bytes of the memo table for each byte of the
  # string) by default, and with more under a higher limit: each join of
  # `(?:ab|cd)` takes a key, and `(?:a{0,45}){0,45}` takes 558.
  def test_linear_time_by_the_keys_of_a_position
    { 512 => true, 513 => false }.each do |n, expected|
      source = "\\A#{'(?:ab|cd)' * n}e"
      VARIANTS.each_value do |optimize|
        program = new_regexp(source.b, ENC, optimize:).program
        assert_equal n, program.memo_all_keys, "#{n} joins (optimize: #{optimize})"
        assert_equal expected, program.linear_time?, "#{n} joins (optimize: #{optimize})"
      end
    end
    source = '(?:a{0,45}){0,45}'.b
    assert compile_tree(source, Naraku.parse(source, ENC), ENC, max_linear_memo_keys_per_char: 1 << 20).linear_time?
  end

  # The locations in a subroutine (of a call that recurses) are not memoized,
  # but those in its lookarounds: the matching from them ends at the end of
  # the lookaround, before the subroutine returns. The block after the call
  # is a location at the top level.
  def test_memo_locations_in_subroutines
    {
      '\A\g<x>(?<x>a(?:b|bc)\g<x>?){0}' => 1, '\A\g<x>(?<x>a(?!b|bc)\g<x>?){0}' => 2,
      '\A\g<x>(?<x>a(?=b|bc)\g<x>?){0}' => 2
    }.each do |source, expected|
      assert_equal expected, memo_locations(source, true).size / 4, source
      regexp = new_regexp(source.b, ENC)
      %w[a ab abc aab aac abcab abaab].each do |string|
        expected_match = search(regexp, string, :never)
        assert_equal expected_match, search(regexp, string, :always), "#{source} on #{string.inspect}"
      end
    end
  end

  # A call in a group may set the group, at a deeper depth, while the
  # matching is in it at the depth of a location: the value of the group at
  # the location is the one that the call gave it, and at the end of the
  # group, the matching reads where the group was entered at that depth. In
  # `\A(?:a|ab?)(b+\g<1>?c|d)\1` on "abbdcbdc", the matching reaches the
  # "c" after the call at 4 with the group 1 that the call set, (3, 4), once
  # with the group entered at 1, and fails ("bbdc" is not repeated), and once
  # entered at 2, and matches. On the longer string, `:auto` uses the memo
  # table after the backtracks of the first way. The same in a lookaround at
  # the top level, and in one in a subroutine.
  RECURSIVE_GROUPS = [
    '\A(?:a|ab?)(b+\g<1>?c|d)\1',
    '\A(?:a|ab?)(b+(\g<1>)?c|d)\1',
    '\A(?:a|ab?)((b+\g<1>?c|d))\2',
    '\A(?:a|ab?)(b+\g<1>?c|d)(?=\1)',
    '\A(?:a|ab?)(?!(b+\g<1>?c|d)\1)bd',
    '\A(?<x>(?!(?<y>b+\g<y>?c|d)\k<y>)bd|z\g<x>){0}(?:a|ab?)\g<x>',
  ].freeze

  def test_groups_set_by_the_calls_in_them
    long = "#{'b' * 6}d#{'c' * 6}"
    RECURSIVE_GROUPS.each do |source|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        ['abbdcbdc', 'abbdcbbdc', "abb#{long}cb#{long}c"].each do |string|
          expected = search(regexp, string, :never)
          assert_equal expected, search(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, search(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
      end
    end
    regexp = new_regexp(RECURSIVE_GROUPS[0].b, ENC)
    assert_equal [[0, 32], [nil, [2, 17]]], search(regexp, "abb#{long}cb#{long}c", :auto)
  end

  # The keys of the locations in a group that a call in it may set depend on
  # where the group was entered, if they depend on its value: in a lookahead
  # too, but not in a group that no call sets, nor without a back reference
  # (a record of a lookahead has where the group ends, and the matching that
  # reaches the key again takes where it was entered from its registers).
  def test_dependencies_on_where_the_groups_were_entered
    entered = Naraku::Compiler::MemoLocations::GROUP_ENTERED
    {
      '\A(?:a|ab?)(b+\g<1>?c|d)\1' => [3, 5], '\A(?:a|ab?)((b+\g<1>?c|d))\2' => [3, 5],
      '\A(?:a|ab?)(?=(b+\g<1>?c|d)\1)' => [3, 5], '\A(?:a|ab?)((b+\g<2>?c|d))\1' => [0, 0],
      '\A(?:a|ab?)(b+\g<1>?c|d)' => [0, 0], '\A(?:a|ab?)(b+c|d)\1' => [0, 0],
      '\A(?:|a)(?=(?<n>a?(?:b\g<n>)?c))[ab]c' => [0, 0]
    }.each do |source, expected|
      VARIANTS.each_value.zip(expected) do |optimize, count|
        deps = memo_deps(source, optimize).select { it[0] == entered }
        assert_equal count, deps.size, "#{source} (optimize: #{optimize})"
      end
    end
  end

  # The locations in a positive lookaround whose contents make a call that
  # recurses are memoized, and their records have the groups set, as in one
  # whose call is expanded: read forward or backward, at the top level or in
  # a subroutine. Not in a negative one, whose records have no groups.
  def test_memo_locations_in_lookarounds_with_calls
    {
      '(?=(?:a|ab)\g<x>)c(?<x>d|e\g<x>){0}' => [2, 2], '(?<=\g<x>(?:a|ab))c(?<x>d|\g<x>e){0}' => [2, 2],
      '\A\g<x>(?<x>a(?=(?:b|bc)\g<x>)|d){0}' => [3, 4], '(?=(?:a|ab)\g<x>)c(?<x>d|e){0}' => [1, 2],
      '(?!(?:a|ab)\g<x>)c(?<x>d|e\g<x>){0}' => [0, 0]
    }.each do |source, expected|
      VARIANTS.each_value.zip(expected) do |optimize, count|
        recorded = memo_locations(source, optimize).each_slice(4).count { it[3] }
        assert_equal count, recorded, "#{source} (optimize: #{optimize})"
      end
    end
  end

  # In a positive lookaround whose contents make calls, a group entered at
  # the depth of a location before it, which a call sets deeper, and which
  # then ends at that depth, begins where it was entered at the location: the
  # record of the location has its end, as for a group that no call sets. In
  # `\A(?:|a)(?=(?<n>a?(?:b\g<n>)?c))[ab]c` on "abcc", the lookahead from 0
  # reaches the join after `a?` at 1 with the group entered at 0, which the
  # call sets to (2, 3) and the lookahead to (0, 4); then the lookahead from
  # 1 reaches the join at 1 with the group entered at 1, and sets it to
  # (1, 4). The same backward. In a lookahead in the lookahead, whose record
  # has the range that its call gave the group: the range replayed is not
  # entered at the depth of the location, and the lookahead from 2 on
  # "aabc" sets the group to (2, 3), not (1, 3) as from 1, where the record
  # of the join after the first `a?` at 2 was made. With the back references
  # of the groups that the calls set in them (the shapes of
  # `RECURSIVE_GROUPS`), in a repetition, and one in another. On the longer
  # strings, a lookahead before them makes `:auto` use the memo table first.
  CALLING_LOOKAROUNDS = {
    '\A(?:|a)(?=(?<n>a?(?:b\g<n>)?c))[ab]c' => %w[abcc abacc abcbcc],
    '\A\w{3}(?:a|)(?<=(?<n>c(?:\g<n>b)?a?))a' => %w[ccba ccbaa cbcba],
    '\A(?:|a|aa)(?=(?<n>a?(?=a?(?:b\g<n>|c))\w))[ab]c' => %w[aabc abc aabcc],
    '\A(?:a|ab?)(?=(b+\g<1>?c|d)\1)' => %w[abbdcbdc abbdcbbdc],
    '\A(?:a|ab?)(?=(b+\g<1>?c|d))\1' => %w[abbdcbdc abbdcbbdc],
    '\A(?:a|ab)(?=(?<x>(?:a|b)\g<x>?c?))\k<x>' => %w[abac abbcbc aabcab],
    '\A(?:(?=(?<x>a|b\g<x>c))\w)*\k<x>' => %w[aa babcab abcbab],
    '\A(?=(?<y>(?<x>a|b\g<y>)c?))\w+\k<x>' => %w[bacbac abca bbacb],
  }.freeze

  # Makes `:auto` use the memo table before the pattern after it, on 20 "x"
  # after the string.
  BEFORE_CALLING_LOOKAROUNDS = '\A(?=(?:\w*?(?:x|xx|x){0,5}y)?)'

  def test_groups_set_by_the_calls_in_lookarounds
    long = "#{'b' * 6}d#{'c' * 6}"
    CALLING_LOOKAROUNDS.each do |source, strings|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        [*strings, "abb#{long}cb#{long}c"].each do |string|
          expected = search(regexp, string, :never)
          assert_equal expected, search(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, search(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
        before = new_regexp("#{BEFORE_CALLING_LOOKAROUNDS}#{source.delete_prefix('\A')}".b, ENC, optimize:)
        strings.each do |string|
          string = "#{string}#{'x' * 20}"
          assert_equal search(before, string, :never), search(before, string, :auto), "#{source} on #{string.inspect}"
          assert_predicate before.program(ENC).memo_visits, :positive?, "#{source} on #{string.inspect}"
        end
      end
    end
    {
      '\A(?:|a)(?=(?<n>a?(?:b\g<n>)?c))[ab]c' => ['abcc', [[0, 3], [nil, [1, 4]]]],
      '\A\w{3}(?:a|)(?<=(?<n>c(?:\g<n>b)?a?))a' => ['ccba', [[0, 4], [nil, [0, 3]]]],
      '\A(?:|a|aa)(?=(?<n>a?(?=a?(?:b\g<n>|c))\w))[ab]c' => ['aabc', [[0, 4], [nil, [2, 3]]]],
    }.each do |source, (string, expected)|
      assert_equal expected, search(new_regexp(source.b, ENC), string, :always), source
    end
  end

  # The shapes of `RECURSIVE_GROUPS` and `CALLING_LOOKAROUNDS`, and others
  # (in repetitions whose iterations may be empty, atomic groups, absence
  # operators, lookbehinds, before conditions), in a recursive group `w`,
  # with their named groups made larger than
  # `Builder::MAX_NESTED_GROUP_NODES` nodes (by empty groups at their
  # beginnings), so that the subroutine of `w` calls their subroutines (see
  # `Builder#build_call`); each with its letters and the longest of the
  # strings of them that it is matched on. The matching with the memo table
  # is the same as without it, with the optimizations and without.
  NESTED_CALLED_GROUPS = [
    ['\A(?<w>z\g<w>|(?:a|ab?)(?<n>b+\g<n>?c|d)\k<n>)', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?:a|ab?)(?=(?<n>b+\g<n>?c|d)\k<n>))', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?:a|ab?)(?=(?<n>b+\g<n>?c|d))\k<n>)', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?:a|ab?)(?!(?<n>b+\g<n>?c|d)\k<n>)bd)', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?:|a)(?=(?<n>a?(?:b\g<n>)?c))[ab]c)', 'abcz', 5],
    ['\A(?<w>z\g<w>|\w{3}(?:a|)(?<=(?<n>c(?:\g<n>b)?a?))a)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?:|a|aa)(?=(?<n>a?(?=a?(?:b\g<n>|c))\w))[ab]c)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?:a|ab)(?=(?<x>(?:a|b)\g<x>?c?))\k<x>)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?:(?=(?<x>a|b\g<x>c))\w)*\k<x>)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?=(?<y>(?<x>a|b\g<y>)c?))\w+\k<x>)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?:(?<n>a\g<n>?b|)c?)*d)', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?:(?<n>a\g<n>?b|)c?){2,4}d)', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?:(?<n>a\g<n>?b|)c?)*\k<n>d)', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?>(?<n>a\g<n>?|ab))c)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?~(?<n>ab\g<n>?))c)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?<n>a|b\g<n>c)?(?(<n>)x|y))', 'abcxyz', 4],
    ['\A(?<w>z\g<w>|\w+(?<=(?<n>b\g<n>?a)))', 'abz', 6],
    ['\A(?<w>z\g<w>|(?<n>(?<m>a\g<m>?b)\g<n>?c)d)', 'abcdz', 4],
    ['(?:z\g<0>|(?<n>a\g<n>?b)c)', 'abcz', 5],
    ['\A(?<x>(?!(?<y>b+\g<y>?c|d)\k<y>)bd|z\g<x>){0}(?:a|ab?)\g<x>', 'abcdz', 4],
    ['\A(?<w>z\g<w>|(?<n>a\g<n>?|b)*?c\k<n>)', 'abcz', 5],
    ['\A(?<w>z\g<w>|(?:(?<n>a\g<n>?)|(?<m>b\g<m>?))+c(?(<n>)a|b))', 'abcz', 5],
  ].freeze

  def test_groups_called_in_subroutines
    padding = '(?:)' * Naraku::Compiler::Builder::MAX_NESTED_GROUP_NODES
    NESTED_CALLED_GROUPS.each do |pattern, letters, max_len|
      source = pattern.gsub(/\(\?<(\w)>/) { "(?<#{::Regexp.last_match(1)}>#{padding}" }
      strings = ['']
      max_len.times { |len| strings.concat(strings.select { it.size == len }.product(letters.chars).map(&:join)) }
      expected = {}
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        strings.each do |string|
          expected[string] ||= search(regexp, string, :never)
          %i[never always auto].each do |mode|
            assert_equal expected[string], search(regexp, string, mode),
                         "#{pattern} on #{string.inspect}, #{mode} (optimize: #{optimize})"
          end
        end
      end
    end
  end

  # The shortest match of an absence operator has no memo locations (in X,
  # also at the alternations or in another absence operator there, and in the
  # loop that reads X from each position in turn): the head of the loop of its
  # ranges is one, whose keys depend on the nearest end (as on the value of a
  # group), and the other locations are those of the pattern with something
  # else in the place of the operator. `linear_time?` is false.
  ABSENCE_LOCATIONS = {
    '(?:a|b)*(?~ab)c' => '(?:a|b)*c', '(?:a|b)*(?<=(?~ab))c' => '(?:a|b)*(?<=b)c',
    '(?:a|b)*(?~(?:a|ab)(?:c|bc))d' => '(?:a|b)*d', '(?~a(?~b|bc)c)d' => 'd', '(?=(?~(?:a|ab)c))' => 'a'
  }.freeze

  def test_memo_locations_with_absence
    nearest = Naraku::Compiler::MemoLocations::NEAREST_END
    ABSENCE_LOCATIONS.each do |source, without|
      VARIANTS.each_value do |optimize|
        assert_equal [[nearest, 0, 0]], memo_deps(source, optimize).select { it[0] == nearest }, source
        assert_equal memo_locations(without, optimize).size + 4, memo_locations(source, optimize).size, source
        refute_predicate new_regexp(source.b, ENC, optimize:), :linear_time?, source
      end
    end
  end

  # Patterns with absence operators: with captures and back references after
  # them, in one another, in lookarounds and atomic groups, in repetitions,
  # whose X matches the empty string, and whose X a DFA reads (with
  # assertions of the positions around it, and on the invalid characters) or
  # does not (X has a back reference, a lookaround, a condition, a call or
  # `\G`, or another absence operator; it may still depend on nothing but
  # the position), and in lookarounds that make calls.
  ABSENCES = [
    '(?~ab)', '(?~abc)x', '\A(?~ab)\z', 'a(?~b)c', '(?~)', '(?~)x', '(?~a*)b', '(?~a?)', '(?~a|)c', '(?~a.*b)',
    '\A.*(?~a.*b)c', '\A(?:(?~ab)c)*d', '(?:(?~ab)|x)*c', '(?~ab|ba)*c', '(?~ab)+c', '\A(?~a)*b', '(?~[ab]{2})',
    '(?~(?:a|aa)*b)c', '(?i)(?~AB)c', '(?~a.b)c', '(?~a|ab)c', '(?~\z)', '(?~$)a', '(?~a\b)', '(?~\bab)', '(?~^a)',
    '(?~a$)', '(?~\u3042)x', '((?~ab))\1', '(a|b)(?~c)\1', '(?~ab)(a|b)\1', '(?~(a)b)c\1?', '(?~a(?~b)c)d',
    '(?~(?~a)b)', '(?~a)(?~b)c', '(?=(?~ab)c)', '(?!(?~ab)c)\w', '\A(?:(?=(?~ab)c)\w)*', '(?>(?~ab))c',
    '(?<=(?~ab)c)', '(?<=c(?~ab))\w', '(?<!(?~ab)c)\w', '(?<=\A(?~ab)c)', '(?<=c(?~a.*b).*\z)', '(?~(a)\1)',
    '(?~(a)\1)x', '(?~a(?=b))c', '(?~(?<=a)b)c', '(?~(?<!a)b)c', '(?~(?>ab|a)c)', '(?~(?=ab)a)c', '(?~\Ga)b',
    '\G(?~ab)', '(a)?(?~(?(1)b|c))d', '(?~\g<x>)(?<x>ab){0}', '(?<x>a(?~b)\g<x>?){0}\g<x>c',
    '(?<=(?~(?<=a)b)c)d', '(?<=(?~(a)\1)c)d', '(?=(?~(a)\1)c)', '(?=(?~ab)\g<x>)c(?<x>d|e\g<x>){0}',
    '(?=\g<x>)(?<x>(?~ab)c|d\g<x>){0}'
  ].freeze

  ABSENCE_STRINGS = [
    *STRINGS, 'bacd', 'cab', 'xabcx', 'abab', 'abcab', 'acbca', "ac\nbc", "a\xFFb".b, "\xFFab".b, "ab\xFF".b,
    "\u3042a\u3044b", "a\u3042b", "ab\u3042c", 'zzzabzz', 'bbbbbcc', 'aaaaaab'
  ].freeze

  ABSENCES.each_with_index do |source, i|
    VARIANTS.each do |suffix, optimize|
      define_method("test_same_with_memo_absence_#{i}#{suffix}") do
        regexp = new_regexp(source.b, ENC, optimize:)
        ABSENCE_STRINGS.each do |string|
          expected = search(regexp, string, :never)
          assert_equal expected, search(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, search(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
          expected = matches(regexp, string, :never)
          assert_equal expected, matches(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, matches(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
        end
      end
    end
  end

  # With the memo table, the DFAs of X find the nearest ends of the shortest
  # matches, from the beginning of the search to the end of the string (read
  # forward), or from the end of the string back (read backward, in a
  # lookbehind), and the keys of the heads of the loops of the ranges depend
  # on them: the matchings visit the memo locations, and the DFAs read the
  # string, as many times as the length of the string, up to a factor (as
  # `LINEAR_VISITS`), with a match of X at the end of the string (at its
  # beginning, read backward) and without one. Where X is not read by a DFA,
  # the visits are as many.
  LINEAR_ABSENCES = {
    '\A.*(?~a.*b)c' => [true, ->(n) { 'a' * n }, ->(n) { "#{'a' * n}b" }],
    '(?<=c(?~b.*a).*\z)' => [true, ->(n) { 'a' * n }, ->(n) { "b#{'a' * n}" }],
    '\A.*(?~(?<=x)a)c' => [false, ->(n) { 'a' * n }],
    '\A.*(?~(a)\1b)c' => [false, ->(n) { 'a' * n }],
  }.freeze

  def test_linear_absences
    LINEAR_ABSENCES.each do |source, (dfa, *strings)|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        strings.each do |string|
          work = [20, 40, 80].map do |n|
            assert_equal :no_match, search(regexp, string.call(n), :always), source
            [regexp.program(ENC).memo_visits, regexp.program(ENC).absence_reads]
          end
          visits, reads = work.transpose
          assert_predicate visits[0], :positive?, source
          assert_operator visits[2] - visits[1], :<=, 2 * (visits[1] - visits[0]), "#{source}: #{visits}"
          assert_equal dfa, reads[0].positive?, "#{source}: #{reads}"
          assert_operator reads[2] - reads[1], :<=, 2 * (reads[1] - reads[0]), "#{source}: #{reads}"
        end
      end
    end
  end

  # Without the memo table, the shortest match of an absence operator reads
  # X every way from each position: a runaway X runs until its timeout (a
  # short one, at the second check point by the fake clock of the tests),
  # read forward (in a lookahead) or backward. With it, the DFAs of X find
  # the nearest ends, and the matching ends. The patterns are in a
  # lookbehind, where Onigmo does not allow them: out of one, it does not
  # stop on them.
  def test_timeout_in_absence
    { '(?<=(?=\A(?~(?:a|aa)*b)))' => [0, 0], '(?<=\A(?~b(?:a|aa)*))\z' => [60, 60] }.each do |source, range|
      regexp = new_regexp(source.b, ENC)
      regexp.program.match_limits = { match_timeout_ns: 1 }
      error = assert_raises(Naraku::Error, source) { search(regexp, 'a' * 60, :never) }
      assert_equal 'the matching ran longer than its timeout', error.message, source
      assert_equal [range, [nil]], search(regexp, 'a' * 60, :always), source
    end
  end

  # The memo locations of the same dependencies share them: the dependency
  # array has each list once. The locations of the `b?` in the atomic groups
  # one in another depend on the groups alone (without the optimizations,
  # those in each `?` also on its count): most have the list of one before.
  def test_shared_dependencies
    [100, 200].each do |n|
      source = "#{'(?>a?' * 20}#{'b?' * n}#{')' * 20}"
      VARIANTS.each_value do |optimize|
        locations, deps = memo_locations_and_deps(source, optimize)
        lists = locations.each_slice(4).map { |start, count| deps[start, count] }
        assert_operator lists.size - lists.uniq.size, :>=, n - 1, "#{source} (optimize: #{optimize})"
        assert_equal lists.uniq.sum(&:size), deps.size, "#{source} (optimize: #{optimize})"
      end
    end
  end

  private

  # The memo locations of the program of `source` (see
  # `Naraku::Compiler#memo_args`).
  def memo_locations(source, optimize) = lower(source, optimize)[-3][0]

  # The dependencies of the memo locations of the program of `source`, each
  # `[kind, index, radix]`, of each location in turn.
  def memo_deps(source, optimize)
    locations, deps = memo_locations_and_deps(source, optimize)
    locations.each_slice(4).flat_map { |start, count| deps[start, count] }
  end

  # The memo locations of the program of `source`, each `[start, count,
  # look_end, captures]` (in a row), and the dependencies that they share
  # (`start` and `count` of each), each `[kind, index, radix]`.
  def memo_locations_and_deps(source, optimize)
    locations, deps = lower(source, optimize)[-3]
    [locations, deps.each_slice(3).to_a]
  end

  # The names of the instructions of the memo locations of the program of
  # `source` (those whose operand `memo` is one), in the order of the
  # locations.
  def location_insns(source, optimize)
    located = lower(source, optimize)[0].each_slice(4).filter_map do |op, *operands|
      name, kinds = Naraku::Program::INSNS[op]
      memo = kinds.index(:memo)
      [operands[memo], name] if memo && operands[memo] != Naraku::Compiler::Lowering::NO_MEMO
    end
    located.sort.map { it[1] }
  end

  # The arguments of `Naraku::Program.new` (but the encoding) for `source`.
  def lower(source, optimize)
    lower_tree(source.b, Naraku.parse(source.b, ENC), ENC, optimize:)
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

NarakuImplementations.test_classes(EngineMemoTest)

# The memo locations of the IR in Ruby (`MemoLocations`), which the tests of
# Kikyo compare with the C.
class EngineMemoLocationsTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8

  # The bits of the groups (compared, or tested by the conditions) are not
  # among the groups whose values the keys of a location depend on, at most
  # `MAX_GROUPS_OF_LOCATION`: a location with more bits than that is memoized,
  # within the most keys of a location.
  def test_bits_of_more_groups_than_by_their_values
    kinds = Naraku::Compiler::MemoLocations
    n = kinds::MAX_GROUPS_OF_LOCATION + 1
    conditions = (1..n).map { "(?(#{it})d)" }.join
    ["\\A(?:#{'(a?)' * n})*b", "\\A#{'(a)?' * n}(?:b|bc)#{conditions}e"].each do |source|
      locations = kinds.new(Naraku::Compiler.new(source.b, Naraku.parse(source.b, ENC), ENC, NARAKU_ENCODING_CACHE).build)
      assert_equal locations.places.size, locations.locations.size, source
      bit_kinds = [kinds::GROUP_EMPTY, kinds::GROUP_SET]
      bits = locations.locations.each_value.map { |deps, _, _| deps.count { bit_kinds.include?(it[0]) } }
      assert_equal n, bits.max, source
    end
  end

  # Each bit of a group (tested by a condition) makes the keys of a location
  # twice as many: a location may have `MAX_GROUP_BITS_OF_LOCATION` of them
  # within the most keys, but not one more.
  def test_most_bits_of_the_groups_of_a_location
    kinds = Naraku::Compiler::MemoLocations
    max_bits = kinds::MAX_GROUP_BITS_OF_LOCATION
    assert_equal kinds::MAX_KEYS_OF_LOCATION, 1 << max_bits
    [max_bits, max_bits + 1].each do |n|
      conditions = (1..n).map { "(?(#{it})d)" }.join
      source = "\\A#{'(a)?' * n}(?:b|bc)#{conditions}e"
      locations = kinds.new(Naraku::Compiler.new(source.b, Naraku.parse(source.b, ENC), ENC, NARAKU_ENCODING_CACHE).build).locations
      bits = locations.each_value.map { |deps, _, _| deps.count { it[0] == kinds::GROUP_SET } }
      assert_equal max_bits, bits.max, source
    end
  end
end
