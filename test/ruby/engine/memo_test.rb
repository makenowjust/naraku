# frozen_string_literal: true

require_relative '../test_helper'

module EngineMemoTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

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
    '(?<x>(?:a|a)*)b\g<x>c',
    '\A(?:\g<x>|a)*c(?<x>a|ab){0}',
    '\A(?=(?:\g<x>)*b)(?<x>a|a){0}',
    '(?<x>a|b)(?:c|d)*\g<x>\k<x>',
    '(?>a|ab)(?:c|bc)d', '\A(?:(?>a|ab)c|a)*d', '(?>(?:a|ab){0,3})(?:b|c)', '(?=a|ab)(?:a|ab)c',
    '(?=(?:a|ab){1,3})\w', '\A(?:(?=(a|ab))\w)*c', '(?<=a|ab)(?:b|c)', '\A(?:(?!a|ab)\w)*c', '(a|ab)(?:c|bc)\1',
    '\A(?:(a)|b)(?:c|d)*\1', '\A(?:a|ab){1,3}(?=b|c)', '\A(?:(?:a|ab)(?=c|bc))*\w*d',
    *COUNTED
  ].freeze

  STRINGS = ['', 'a', 'ab', 'aa', 'abc', 'abcd', 'aab', 'aaab', 'aaaa', 'aaaac', 'aaaaab', 'xxxxz', 'xxyxz', 'abcabcd',
             'aaaaaaaaaaaab', 'abcbcd', 'abcbcbcd', 'aaabaaac', 'ababababd', 'abba', 'aabaabc', 'acdce', 'bdbde',
             'aAbB', 'adcd', 'abac', 'bbaac', 'ababc', 'abababc', 'aabbc', 'cccd', 'abcabcabcd'].freeze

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

  # Exponential without the memo table, beyond the timeout of the tests.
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

  def test_dependencies_on_the_groups_compared
    group_empty = Naraku::Compiler::Runtime::MEMO_DEP_GROUP_EMPTY
    group = Naraku::Compiler::Runtime::MEMO_DEP_GROUP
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

  def test_dependencies_on_the_groups_tested
    runtime = Naraku::Compiler::Runtime
    group_kinds = [runtime::MEMO_DEP_GROUP, runtime::MEMO_DEP_GROUP_EMPTY, runtime::MEMO_DEP_GROUP_SET]
    {
      '\A(a)?(?:b|bc)(?(1)d|e)' => [[runtime::MEMO_DEP_GROUP_SET, 1, 2]],
      '\A(a)?(?:b|bc)(?(1)\1|e)' => [[runtime::MEMO_DEP_GROUP, 1, 0]],
      '\A(?:()|b)*(?(1)c|d)' => [[runtime::MEMO_DEP_GROUP_EMPTY, 1, 2], [runtime::MEMO_DEP_GROUP_SET, 1, 2]],
    }.each do |source, expected|
      VARIANTS.each_value do |optimize|
        deps = memo_deps(source, optimize).select { group_kinds.include?(it[0]) }
        assert_equal expected.sort, deps.uniq.sort, "#{source} (optimize: #{optimize})"
      end
    end
  end

  def test_linear_time_by_the_bits_of_the_groups_compared
    { 6 => [449, true], 7 => [1025, false] }.each do |n, (keys, expected)|
      source = "\\A(?:#{'(a?)' * n})*b".b
      program = compile_tree(source, Naraku.parse(source, ENC), ENC, max_linear_memo_keys_per_char: 512)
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
      '(?~abc)' => false, '(?:a{0,30}){0,30}' => true, '(?:a{0,45}){0,45}' => true, '(?:a|a){0,1000}' => true,
      '(?:a|ab){2,1000}c' => true,
      '(a*)*b' => true, '(?:(a)|b?)*c' => true, '(?:(?!(a))b?)*c' => true, '(?=(a))*' => false,
      '\A(?:(?=(?:()|b){0,2}(?<=b))c?){0,2}' => false
    }.each do |source, expected|
      VARIANTS.each_value { assert_equal expected, new_regexp(source.b, ENC, optimize: it).linear_time?, source }
    end
  end

  def test_linear_time_with_calls
    { '(?<x>a|b)\g<x>' => true, '(?<x>(?:a|a)*){0}\g<x>b' => true, '(?<x>a)\g<x>\k<x+0>' => false }.each do |source, expected|
      assert_equal expected, new_regexp(source.b, ENC).linear_time?, source
      refute_predicate new_regexp(source.b, ENC, optimize: false), :linear_time?, source
    end
  end

  def test_linear_time_with_conditions_of_levels
    {
      '(?<x>a)\g<x>(?:b|b)*(?(<x>)c)' => true, '(?<x>a)\g<x>(?:b|b)*(?(<x+0>)c)' => false,
      '(?<x>a)(?(<x>)c)' => true, '(?<x>a)(?(<x+0>)c)' => false
    }.each do |source, expected|
      assert_equal expected, new_regexp(source.b, ENC).linear_time?, source
    end
    VARIANTS.each_value { assert_empty memo_locations('(?<x>a)(?:b|b)*(?(<x+0>)c)', it) }
  end

  def test_exponential_with_calls
    regexp = new_regexp('\A(?:\g<x>)*b(?<x>a|a){0}'.b, ENC)
    assert_equal :no_match, search(regexp, 'a' * 200, :auto)
  end

  def test_iterations_left
    VARIANTS.each_value do |optimize|
      regexp = new_regexp('\A(?:a|a){0,100000}b'.b, ENC, optimize:)
      assert_predicate regexp, :linear_time?
      assert_equal :no_match, search(regexp, 'a' * 20_000, :auto)
    end
  end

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
      assert_equal :no_match, search(regexp, 'a' * 2000, :auto)
    end
  end

  # `{2,1000}` takes 2 + 10 keys at the join of its iteration, 10 at its
  # head and one at its exit.
  def test_keys_of_the_iterations_left
    VARIANTS.each_value do |optimize|
      { 23 => true, 22 => false }.each do |max, expected|
        source = '\A(?:a|ab){2,1000}c'.b
        program = compile_tree(source, Naraku.parse(source, ENC), ENC, optimize:, max_linear_memo_keys_per_char: max)
        assert_equal expected, program.linear_time?, "at most #{max} keys"
      end
    end
  end

  def test_linear_time_with_counted_repetitions
    source = "#{'(?:a|ab){0,40}(?:b|ba){0,40}' * 3}c"
    VARIANTS.each_value do |optimize|
      regexp = new_regexp(source.b, ENC, optimize:)
      assert_predicate regexp, :linear_time?
      assert_equal :no_match, search(regexp, 'ab' * 100, :auto)
    end
  end

  def test_keys_of_the_countdown
    {
      '\A(?:a|a){0,16}b' => [17, 33], '\A(?:a|a){0,17}b' => [6, 11], '\A(?:a|a){0,1000}b' => [11, 21],
      '\A(?:a|ab){2,1000}c' => [23, 23], "#{'(?:a|ab){0,40}(?:b|ba){0,40}' * 3}c" => [78, 78]
    }.each do |source, keys|
      VARIANTS.each_value.zip(keys) do |optimize, expected|
        assert_equal expected, new_regexp(source.b, ENC, optimize:).program.memo_countdown_keys, source
      end
    end
  end

  def test_countdown_of_large_upper_bounds
    source = "#{'(?:a|a){0,100000}' * 200}[bc]?\\z"
    VARIANTS.each_value do |optimize|
      regexp = new_regexp(source.b, ENC, optimize:)
      program = regexp.program(ENC).upgrade
      program.interrupt_after = 64
      assert_equal [[81, 81], [nil]], search(regexp, "#{'a' * 80}!", :auto)
    end
  end

  MERGES = {
    '\A(?:ab|cd)e' => [%i[memo], %i[memo]],
    '\A(?:ab|cd)' => [[], []],
    'ab|cd' => [[], []],
    '\A(?:ab|cd)(?:ef|gh)i' => [%i[memo memo], %i[memo memo]],
    '(?>ab|a)c' => [%i[memo], %i[memo]],
    '(?=ab|a)c' => [%i[memo], %i[memo]],
    '(?!ab|a)c' => [%i[memo], %i[memo]],
    '\A(?:ab|cd)*e' => [%i[loop_peek], %i[repeat_greedy memo]],
    '\A(?:ab|cd)*?e' => [%i[memo], %i[repeat_reluctant memo]],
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

  def test_backreference_after_many_failed_starts
    regexp = new_regexp('(a+)b\1'.b, ENC)
    prefix = 'a' * 96
    %i[never always auto].each do |mode|
      assert_equal :no_match, search(regexp, "#{prefix}bc", mode)
      assert_equal [[93, 100], [nil, [93, 96]]], search(regexp, "#{prefix}baaa", mode)
    end
  end

  def test_searches_again_keep_the_memo_table
    regexp = new_regexp('(?:a|a)*c|a'.b, ENC)
    visits = [20, 40, 80].map do |n|
      string = 'a' * n
      assert_equal (0...n).map { [[it, it + 1], [nil]] }, matches(regexp, string, :always)
      all = regexp.program(ENC).memo_visits
      search(regexp, string, :always)
      assert_operator all, :>, 2 * regexp.program(ENC).memo_visits, "on #{n} characters"
      all
    end
    assert_operator visits[2] - visits[1], :<=, 2 * (visits[1] - visits[0]), visits.inspect
  end

  def test_linear_time_by_the_keys_of_a_position
    { 512 => true, 513 => false }.each do |n, expected|
      source = "\\A#{'(?:ab|cd)' * n}e".b
      VARIANTS.each_value do |optimize|
        program = compile_tree(source, Naraku.parse(source, ENC), ENC, optimize:, max_linear_memo_keys_per_char: 512)
        assert_equal n, program.memo_all_keys, "#{n} joins (optimize: #{optimize})"
        assert_equal expected, program.linear_time?, "#{n} joins (optimize: #{optimize})"
      end
    end
  end

  def test_no_limit_of_the_keys_by_default
    ["\\A#{'(?:x*?)?' * 400}\\z", "\\A#{'(?:ab|cd)' * 513}e"].each do |source|
      VARIANTS.each_value do |optimize|
        assert_predicate new_regexp(source.b, ENC, optimize:), :linear_time?, "#{source} (optimize: #{optimize})"
      end
    end
    source = "\\A#{'(?:x*?)?' * 400}\\z".b
    refute compile_tree(source, Naraku.parse(source, ENC), ENC, max_linear_memo_keys_per_char: 512).linear_time?
  end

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
    long_string = "abb#{long}cb#{long}c"
    RECURSIVE_GROUPS.each do |source|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        ['abbdcbdc', 'abbdcbbdc', long_string].each do |string|
          expected = search(regexp, string, :never)
          assert_equal expected, search(regexp, string, :always), "#{source} on #{string.inspect}, always"
          assert_equal expected, search(regexp, string, :auto), "#{source} on #{string.inspect}, auto"
          next unless string == long_string

          assert_predicate regexp.program(ENC).memo_visits, :positive?, "#{source} on #{string.inspect}, auto"
        end
      end
    end
    regexp = new_regexp(RECURSIVE_GROUPS[0].b, ENC)
    assert_equal [[0, 32], [nil, [2, 17]]], search(regexp, long_string, :auto)
  end

  def test_dependencies_on_where_the_groups_were_entered
    entered = Naraku::Compiler::Runtime::MEMO_DEP_GROUP_ENTERED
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

  # Makes `:auto` use the memo table before the pattern after it.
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

  REGISTERS_SET_AGAIN = {
    '\A(?:a|ab)*\g<s>\g<s>c(?<s>(?:b|bb){2,9}){0}' => {
      'abbc' => :no_match, 'abbbbc' => [[0, 6], [nil, [3, 5]]],
      "a#{'b' * 12}c" => [[0, 14], [nil, [10, 13]]], "a#{'b' * 22}c" => [[0, 24], [nil, [10, 23]]]
    },
    '\A(?:(?=(?:a|ab){2,9}c)\w)*' => { 'aaaaaaaac' => [[0, 7], [nil]], 'aababc' => [[0, 2], [nil]] },
    '\A(?:(?=\g<t>c)\w)*(?<t>(?:a|ab){2,9}){0}' => {
      'aaaaaaaac' => [[0, 7], [nil, [6, 8]]], 'aababc' => [[0, 2], [nil, [1, 5]]]
    },
  }.freeze

  def test_registers_set_again_after_memo_locations
    REGISTERS_SET_AGAIN.each do |source, results|
      VARIANTS.each_value do |optimize|
        regexp = new_regexp(source.b, ENC, optimize:)
        before = new_regexp("#{BEFORE_CALLING_LOOKAROUNDS}#{source.delete_prefix('\A')}".b, ENC, optimize:)
        visits = results.map do |string, expected|
          where = "#{source} on #{string.inspect} (optimize: #{optimize})"
          assert_equal expected, search(regexp, string, :never), "#{where}, never"
          assert_equal expected, search(regexp, string, :always), "#{where}, always"
          always = regexp.program(ENC).memo_visits
          assert_equal expected, search(before, "#{string}#{'x' * 20}", :auto), "#{where}, auto"
          [always, before.program(ENC).memo_visits]
        end
        assert visits.transpose.all? { |counts| counts.any?(&:positive?) }, "#{source} (optimize: #{optimize}): #{visits}"
      end
    end
  end

  # Padded beyond `FlatNodes::MAX_NESTED_GROUP_NODES`, so that the subroutine of
  # `w` calls the subroutines of the named groups.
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
    padding = '(?:)' * Naraku::Compiler::FlatNodes::MAX_NESTED_GROUP_NODES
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

  ABSENCE_LOCATIONS = {
    '(?:a|b)*(?~ab)c' => '(?:a|b)*c', '(?:a|b)*(?<=(?~ab))c' => '(?:a|b)*(?<=b)c',
    '(?:a|b)*(?~(?:a|ab)(?:c|bc))d' => '(?:a|b)*d', '(?~a(?~b|bc)c)d' => 'd', '(?=(?~(?:a|ab)c))' => 'a'
  }.freeze

  def test_memo_locations_with_absence
    nearest = Naraku::Compiler::Runtime::MEMO_DEP_NEAREST_END
    ABSENCE_LOCATIONS.each do |source, without|
      VARIANTS.each_value do |optimize|
        assert_equal [[nearest, 0, 0]], memo_deps(source, optimize).select { it[0] == nearest }, source
        assert_equal memo_locations(without, optimize).size + 4, memo_locations(source, optimize).size, source
        refute_predicate new_regexp(source.b, ENC, optimize:), :linear_time?, source
      end
    end
  end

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

  LINEAR_ABSENCES = {
    '\A.*(?~a.*b)c' => [->(n) { 'a' * n }, ->(n) { "#{'a' * n}b" }],
    '(?<=c(?~b.*a).*\z)' => [->(n) { 'a' * n }, ->(n) { "b#{'a' * n}" }],
    '\A.*(?~(?<=x)a)c' => [->(n) { 'a' * n }],
    '\A.*(?~(a)\1b)c' => [->(n) { 'a' * n }],
  }.freeze

  def test_linear_absences
    LINEAR_ABSENCES.each do |source, strings|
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
          assert_operator reads[2] - reads[1], :<=, 2 * (reads[1] - reads[0]), "#{source}: #{reads}"
        end
      end
    end
  end

  # In a lookbehind, as Onigmo does not stop on them out of one.
  def test_timeout_in_absence
    { '(?<=(?=\A(?~(?:a|aa)*b)))' => [0, 0], '(?<=\A(?~b(?:a|aa)*))\z' => [60, 60] }.each do |source, range|
      regexp = new_regexp(source.b, ENC)
      program = regexp.program(ENC)
      program.clock_step = 1_000_000
      program.match_limits = program.match_limits.with(match_timeout_ns: 1)
      error = assert_raises(Naraku::Error, source) { search(regexp, 'a' * 60, :never) }
      assert_equal 'the matching ran longer than its timeout', error.message, source
      assert_equal [range, [nil]], search(regexp, 'a' * 60, :always), source
    end
  end

  def test_iterations_left_with_empty_iterations
    runtime = Naraku::Compiler::Runtime
    ['', '\b', '(?=a)', '(?<=a)', '(?!b)', '\K', 'b?', 'b*', '(?~a)', '(d?)', '(?(1)b)', '\g<1>', 'b'].each do |body|
      source = "\\A(d?)(?:a|ab|#{body}){2,5}c"
      checked = VARIANTS.each_value.sum do |optimize|
        locations, deps = memo_locations_and_deps(source, optimize)
        lists = locations.each_slice(4).map { |start, count| deps[start, count] }
        lefts = lists.select { |list| list.any? { |kind, _, radix| kind == runtime::MEMO_DEP_REMAINING && radix > 1 } }
        lefts.each do |list|
          _, repeat, = list.find { it[0] == runtime::MEMO_DEP_REMAINING }
          empty = list.any? { |kind, index, _| [runtime::MEMO_DEP_EMPTY, runtime::MEMO_DEP_EMPTY_SKIP].include?(kind) && index == repeat }
          assert_equal body != 'b', empty, "#{source} (optimize: #{optimize})"
        end
        lefts.size
      end
      assert_predicate checked, :positive?, source
    end
  end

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

  def memo_locations(source, optimize) = lower(source, optimize)[-3][0]

  def memo_deps(source, optimize)
    locations, deps = memo_locations_and_deps(source, optimize)
    locations.each_slice(4).flat_map { |start, count| deps[start, count] }
  end

  def memo_locations_and_deps(source, optimize)
    locations, deps = lower(source, optimize)[-3]
    [locations, deps.each_slice(3).to_a]
  end

  def location_insns(source, optimize)
    located = lower(source, optimize)[0].each_slice(4).filter_map do |op, *operands|
      name, kinds = Naraku::Program::INSNS[op]
      memo = kinds.index(:memo)
      [operands[memo], name] if memo && operands[memo] != Naraku::Compiler::Runtime::NO_MEMO
    end
    located.sort.map { it[1] }
  end

  def lower(source, optimize)
    lower_tree(source.b, Naraku.parse(source.b, ENC), ENC, optimize:)
  end

  # The NFA and the DFA have no memo table.
  def matches(regexp, string, memo_mode)
    regexp.engine = :backtrack
    regexp.memo_mode = memo_mode
    regexp.matches(string, ENC).map { [it.range, it.captures] }
  end

  def search(regexp, string, memo_mode)
    regexp.engine = :backtrack
    regexp.memo_mode = memo_mode
    match = regexp.search(string, ENC)
    match ? [match.range, match.captures] : :no_match
  end
end

NarakuImplementations.test_classes(EngineMemoTest)

class EngineMemoLocationsTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8

  # The bits of the groups do not count against `MEMO_MAX_GROUPS`.
  def test_bits_of_more_groups_than_by_their_values
    locations_class = Naraku::Compiler::MemoLocations
    runtime = Naraku::Compiler::Runtime
    n = runtime::MEMO_MAX_GROUPS + 1
    conditions = (1..n).map { "(?(#{it})d)" }.join
    ["\\A(?:#{'(a?)' * n})*b", "\\A#{'(a)?' * n}(?:b|bc)#{conditions}e"].each do |source|
      locations = locations_class.new(Naraku::Compiler.new(source.b, Naraku.parse(source.b, ENC), ENC, NARAKU_ENCODING_CACHE).build)
      assert_equal locations.places.size, locations.locations.size, source
      bit_kinds = [runtime::MEMO_DEP_GROUP_EMPTY, runtime::MEMO_DEP_GROUP_SET]
      bits = locations.locations.each_value.map { |deps, _, _| deps.count { bit_kinds.include?(it[0]) } }
      assert_equal n, bits.max, source
    end
  end

  def test_most_bits_of_the_groups_of_a_location
    locations_class = Naraku::Compiler::MemoLocations
    runtime = Naraku::Compiler::Runtime
    max_bits = locations_class::MAX_GROUP_BITS_OF_LOCATION
    assert_equal locations_class::MAX_KEYS_OF_LOCATION, 1 << max_bits
    [max_bits, max_bits + 1].each do |n|
      conditions = (1..n).map { "(?(#{it})d)" }.join
      source = "\\A#{'(a)?' * n}(?:b|bc)#{conditions}e"
      locations = locations_class.new(Naraku::Compiler.new(source.b, Naraku.parse(source.b, ENC), ENC, NARAKU_ENCODING_CACHE).build).locations
      bits = locations.each_value.map { |deps, _, _| deps.count { it[0] == runtime::MEMO_DEP_GROUP_SET } }
      assert_equal max_bits, bits.max, source
    end
  end
end
