# frozen_string_literal: true

require_relative '../test_helper'

module EngineExecutionSettingsTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  DEFAULTS = Naraku::MatchLimits::DEFAULT

  TIMEOUT = 'the matching ran longer than its timeout'
  STACK_LIMIT = 'the matching used more stack than its limit'
  MEMO_LIMIT = 'the matching used more memo table than its limit'

  LIMIT_SWITCHES = {
    max_match_stack_size: ->(n) { "(**max_match_stack_size=#{n})" },
    max_memo_table_size: ->(n) { "(**max_memo_table_size=#{n})" },
    match_timeout_ns: ->(n) { format('(*timeout=%d.%09d)', n / 1_000_000_000, n % 1_000_000_000) },
  }.freeze

  def test_match_limits
    assert_equal Naraku::MatchLimits.new(
      max_match_stack_size: Naraku::C::DEFAULT_MAX_MATCH_STACK_SIZE, max_memo_table_size: Naraku::C::DEFAULT_MAX_MEMO_TABLE_SIZE,
      match_timeout_ns: nil
    ), DEFAULTS
    assert_equal Naraku::C::DEFAULT_MATCH_TIMEOUT_NS, DEFAULTS.to_ext[:match_timeout_ns]
    assert_raises(ArgumentError) { Naraku::MatchLimits.new(timeout: 1) }

    limits = Naraku::MatchLimits.new(max_match_stack_size: 1, max_memo_table_size: 2, match_timeout_ns: 4)
    assert_equal({ max_match_stack_size: 1, max_memo_table_size: 2, match_timeout_ns: 4 }, limits.to_ext)
    assert_equal limits, Naraku::MatchLimits.from_ext(limits.to_ext)
    assert_equal limits, compile('a', match_limits: limits).match_limits

    size_max = [-1].pack('j').unpack1('J')
    unlimited = DEFAULTS.with(max_match_stack_size: nil, max_memo_table_size: nil, match_timeout_ns: nil)
    assert_equal DEFAULTS.to_ext.merge(max_match_stack_size: size_max, max_memo_table_size: size_max, match_timeout_ns: 0),
                 unlimited.to_ext
    assert_equal unlimited, Naraku::MatchLimits.from_ext(unlimited.to_ext)
    assert_equal unlimited, compile('a', match_limits: unlimited).match_limits
  end

  def test_limits_lowered_by_the_pattern
    LIMIT_SWITCHES.each do |field, switch|
      host = 1_000_000
      { 999_999 => 999_999, 1_000_001 => host, 1 => 1 }.each do |written, expected|
        prog = compile("#{switch.call(written)}a", match_limits: DEFAULTS.with(field => host))
        assert_equal DEFAULTS.with(field => expected), prog.match_limits, "#{field}: #{written} written"
      end
      prog = compile("#{switch.call(1_000)}a")
      assert_equal DEFAULTS.with(field => 1_000), prog.match_limits, field
    end
  end

  def test_upgrade_switches
    { '(**upgrade_len=0)(a|b)*c' => ['abac', [0, 4], [2, 3]], '(**upgrade_ticks=0)(a|b)*c' => ['abac', [0, 4], [2, 3]],
      '(**upgrade_len=1)(**upgrade_ticks=1)(a|b)*c' => ['xabac', [1, 5], [3, 4]] }.each do |source, (string, whole, group)|
      match = new_regexp(source.b, ENC).search(string, ENC)
      assert_equal [whole, group], [match[0], match[1]], source
    end
    { '(**upgrade_len=18446744073709551616)a' => :INVALID_SWITCH_VALUE, '(**upgrade_ticks=1.5)a' => :INVALID_SWITCH_VALUE,
      '(**upgrade_len)a' => :INVALID_SWITCH_VALUE, '(*upgrade_ticks=1)a' => :WRONG_SWITCH_FORM }.each do |source, name|
      error = assert_raises(Naraku::ParseError, source) { new_regexp(source.b, ENC).program(ENC) }
      assert_equal Naraku::ErrorCode.const_get(name), error.code, source
    end
  end

  def test_changing_match_options_after_construction_does_not_break_search
    [true, false].each do |optimize|
      options = { memo_table: :evict }
      regexp = new_regexp('a'.b, ENC, optimize:, match_options: options)
      options[:memo_table] = :unknown
      [ENC, Naraku::Encoding::US_ASCII].each do |enc|
        assert_equal [1, 2], regexp.search('ba', enc).range
      end
    end
  end

  def test_settings_written_again
    prog = compile('(**upgrade_len=1)(**upgrade_len=2)(**memo_table=none)(**memo_table=evict)a', match_options: { upgrade_len: 3 })
    assert_equal({ memo_table: :evict, upgrade_len: 2, upgrade_ticks: 10_000 }, prog.match_options)
    host = DEFAULTS.with(max_match_stack_size: 4, match_timeout_ns: 3_000_000_000)
    prog = compile('(**max_match_stack_size=5)(**max_match_stack_size=3)(*timeout=4)(*timeout=2)a', match_limits: host)
    assert_equal host.with(max_match_stack_size: 3, match_timeout_ns: 2_000_000_000), prog.match_limits
    prog = compile('(**max_match_stack_size=3)(**max_match_stack_size=5)a', match_limits: DEFAULTS.with(max_match_stack_size: 2))
    assert_equal DEFAULTS.with(max_match_stack_size: 2), prog.match_limits
  end

  def test_timeout_of_the_host_without_a_timeout
    prog = compile('(*timeout=2.5)a', match_limits: DEFAULTS.with(match_timeout_ns: nil))
    assert_equal 2_500_000_000, prog.match_limits.match_timeout_ns
    assert_nil compile('a', match_limits: DEFAULTS.with(match_timeout_ns: nil)).match_limits.match_timeout_ns
    assert_equal 2_500_000_000, new_regexp('(*timeout=2.5)a'.b, ENC).program.match_limits.match_timeout_ns
  end

  def test_sizes_of_the_host_without_a_limit
    %i[max_match_stack_size max_memo_table_size].each do |field|
      prog = compile("#{LIMIT_SWITCHES[field].call(1_000)}a", match_limits: DEFAULTS.with(field => nil))
      assert_equal 1_000, prog.match_limits.public_send(field), field
      assert_nil compile('a', match_limits: DEFAULTS.with(field => nil)).match_limits.public_send(field), field
    end
  end

  def test_limits_of_a_matching
    string = 'a' * 100_000
    prog = compile('(*timeout=0.000000001)\A[a-z]*\d')
    prog.engine = :backtrack
    assert_stops(TIMEOUT) { prog.match_at(string, 0) }
    prog.match_limits = prog.match_limits.with(match_timeout_ns: 1 << 40)
    assert_nil prog.match_at(string, 0)
    prog.match_limits = nil
    assert_stops(TIMEOUT) { prog.match_at(string, 0) }

    prog = compile('(**max_match_stack_size=4096)\A(a|b)*c')
    prog.engine = :backtrack
    assert_stops(STACK_LIMIT) { prog.match_at(string, 0) }
    prog.match_limits = prog.match_limits.with(max_match_stack_size: 64 << 20)
    assert_nil prog.match_at(string, 0)
  end

  def test_memo_table_of_the_program
    strategies = %i[auto keep_all evict none]
    strategies.each do |strategy|
      [nil, *strategies].each do |host|
        options = host && { memo_table: host, upgrade_len: 1, upgrade_ticks: 2 }
        prog = compile("(**memo_table=#{strategy})a", match_options: options)
        expected = host ? { memo_table: strategy, upgrade_len: 1, upgrade_ticks: 2 } : { memo_table: strategy, upgrade_len: 4096, upgrade_ticks: 10_000 }
        assert_equal(expected, prog.match_options, "#{strategy} over #{host.inspect}")
      end
      prog = compile('a', match_options: { memo_table: strategy })
      assert_equal({ memo_table: strategy, upgrade_len: 4096, upgrade_ticks: 10_000 }, prog.match_options, "#{strategy} of the host")
    end
    assert_equal :auto, compile('a').match_options[:memo_table]
  end

  # On 300 characters, its memo table takes more than 64 bytes and at most 80.
  EXPONENTIAL = '\A(?:a|aa)*b'

  def test_memo_table_strategies
    expected = {
      # strategy => [no limit, 80 bytes, 64 bytes, 0]
      auto: [600, 600, MEMO_LIMIT, MEMO_LIMIT],
      keep_all: [600, 600, MEMO_LIMIT, MEMO_LIMIT],
      evict: [600, 600, TIMEOUT, TIMEOUT],
      none: [TIMEOUT, TIMEOUT, TIMEOUT, TIMEOUT],
    }
    expected.each do |strategy, results|
      [nil, 80, 64, 0].zip(results) do |limit, result|
        prog = compile("(**memo_table=#{strategy})#{EXPONENTIAL}",
                       match_limits: DEFAULTS.with(max_memo_table_size: limit))
        prog.clock_step = 1_000_000
        prog.match_limits = prog.match_limits.with(match_timeout_ns: 100_000_000)
        name = "#{strategy} within #{limit.inspect}"
        assert_equal result, visits_or_error(prog, 'a' * 300), name
      end
    end
    { auto: MEMO_LIMIT, keep_all: MEMO_LIMIT, evict: 0, none: 0 }.each do |strategy, result|
      prog = compile("(**memo_table=#{strategy})#{EXPONENTIAL}", match_limits: DEFAULTS.with(max_memo_table_size: 0))
      assert_equal result, visits_or_error(prog, 'a' * 16), strategy
    end
  end

  def test_memo_table_auto
    source = '\A(?:a|aa)*(a)\1b'
    refute_predicate new_regexp(source.b, ENC), :linear_time?
    { auto: 0, keep_all: MEMO_LIMIT, evict: 0 }.each do |strategy, result|
      prog = compile(source, match_limits: DEFAULTS.with(max_memo_table_size: 0), match_options: { memo_table: strategy })
      assert_equal result, visits_or_error(prog, 'a' * 16), strategy
    end
  end

  def test_memo_stack_limit
    string = "#{'a' * 1000}ca"
    {
      '\A(?>[ab]*)c' => [true, { none: [0, 1001], keep_all: STACK_LIMIT, evict: [0, 1001], auto: STACK_LIMIT }],
      '\A(a)(?>[ab]*)c\1' => [false, { none: [0, 1002], keep_all: STACK_LIMIT, evict: [0, 1002], auto: [0, 1002] }],
    }.each do |source, (linear, results)|
      assert_equal linear, new_regexp(source.b, ENC).linear_time?, source
      results.each do |strategy, result|
        name = "#{source}, #{strategy}"
        range, visits = range_and_visits(source, strategy, 16_384, string)
        assert_equal result, range, name
        next if strategy == :none

        unlimited_range, all_visits = range_and_visits(source, strategy, nil, string)
        assert_equal results[:none], unlimited_range, name
        assert_predicate visits, :positive?, name
        assert_operator visits, :<, all_visits, name
      end
    end
  end

  def test_memo_table_of_a_matching
    prog = compile("(**memo_table=keep_all)#{EXPONENTIAL}", match_limits: DEFAULTS.with(max_memo_table_size: 0))
    assert_equal MEMO_LIMIT, visits_or_error(prog, 'a' * 16)
    { evict: 0, none: 0, keep_all: MEMO_LIMIT, auto: MEMO_LIMIT }.each do |strategy, result|
      prog.match_options = { memo_table: strategy }
      assert_equal result, visits_or_error(prog, 'a' * 16), strategy
    end
    prog.match_options = nil
    assert_equal MEMO_LIMIT, visits_or_error(prog, 'a' * 16)

    prog = compile("(**memo_table=none)#{EXPONENTIAL}")
    prog.match_options = { memo_table: :auto }
    assert_equal 600, visits_or_error(prog, 'a' * 300)
    assert_raises(ArgumentError) { prog.match_options = { memo_table: :fast } }
    assert_raises(ArgumentError) { prog.match_options = { strategy: :auto } }
  end

  def test_memo_table_without_memo_locations
    %i[auto keep_all evict none].each do |strategy|
      source = "(**memo_table=#{strategy})(?<x>(?:a|b)*c)\\k<x+0>"
      prog = compile(source, match_limits: DEFAULTS.with(max_memo_table_size: 0))
      assert_equal 0, prog.memo_all_keys, strategy
      assert_equal 0, visits_or_error(prog, 'ab' * 8), strategy
      prog.match_options = { memo_table: strategy }
      assert_equal 0, visits_or_error(prog, 'ab' * 8), strategy
    end
  end

  # On 101 characters, the table of `(?~a.*b)` takes 816 bytes.
  def test_absence_tables_within_the_limit_of_the_memo_table
    strings = ["#{'a' * 100}c", "#{'a' * 50}b#{'a' * 49}c", 'a' * 101]
    { 816 => false, 4096 => true, nil => true }.each do |limit, dfa|
      prog = compile('\A.*(?~a.*b)c', match_limits: DEFAULTS.with(max_memo_table_size: limit))
      prog.engine = :backtrack
      strings.each do |string|
        prog.memo_mode = :never
        expected = [prog.search(string, 0)]
        %i[always auto].each do |mode|
          prog.memo_mode = mode
          assert_equal expected, [prog.search(string, 0)], "#{string} within #{limit}, #{mode}"
          next unless mode == :always

          assert_equal dfa, prog.absence_reads.positive?, "#{string} within #{limit}"
        end
      end
    end
  end

  NFA_PATTERNS = [
    ['(a|b)*c', 'xxababcxx'], ['.*(a)', 'xxaxx'], ['(?:x|y)+?(\d+)', 'xy123'], ['^(\w+)@(\w+)$', "a\nb@c\n"],
    ['(?i)(stra(ss|ß)e)', 'STRASSE'], ['\b(foo|bar)\b', 'a bar b']
  ].freeze

  def test_no_backtrack
    NFA_PATTERNS.each do |source, string|
      regexp = new_regexp("(**no_backtrack)#{source}".b, ENC)
      refute_includes engines_of(regexp, string), :backtrack, source
      expected = new_regexp(source.b, ENC).matches(string, ENC).map(&:to_a)
      assert_equal expected, regexp.matches(string, ENC).map(&:to_a), source
      regexp = new_regexp("(**max_dfa_cache_size=1)(**no_backtrack)#{source}".b, ENC)
      refute_includes engines_of(regexp, string), :backtrack, "#{source} with a small DFA cache"
      assert_equal expected, regexp.matches(string, ENC).map(&:to_a), "#{source} with a small DFA cache"
    end
    regexp = new_regexp('(**max_dfa_cache_size=1)[ab]*c'.b, ENC)
    regexp.program(ENC).upgrade
    assert_equal [0, 2001], regexp.search("#{'ab' * 1000}c", ENC)&.range
    %w[(**no_backtrack) (**max_dfa_cache_size=1)(**no_backtrack)].each do |head|
      regexp = new_regexp("#{head}[ab]*c".b, ENC)
      assert_equal [0, 2001], regexp.search("#{'ab' * 1000}c", ENC)&.range, head
      refute_includes regexp.program(ENC).engines_used, :backtrack, head
    end
  end

  def test_searches_in_schemes_not_read_backward
    {
      'UTF-8' => [ENC, [[0, 2], [3, 5]]],
      'UTF-16LE' => [Naraku::Encoding::UTF_16LE, [[0, 4], [6, 10]]],
      'UTF-16BE' => [Naraku::Encoding::UTF_16BE, [[0, 4], [6, 10]]],
      'UTF-32LE' => [Naraku::Encoding::UTF_32LE, [[0, 8], [12, 20]]],
      'UTF-32BE' => [Naraku::Encoding::UTF_32BE, [[0, 8], [12, 20]]],
    }.each do |name, (enc, ranges)|
      string = 'ab cd'.encode(name).b
      ['[a-z]\w*', '(**no_backtrack)[a-z]\w*'].each do |source|
        regexp = new_regexp(source.encode(name).b, enc)
        regexp.program(enc).upgrade
        assert_equal ranges, regexp.matches(string, enc).map(&:range), "#{source} in #{name}"
        assert regexp.match?(string, enc), "#{source} in #{name}"
      end
    end
  end

  def test_searches_of_patterns_beginning_with_a_dot_star
    {
      '.*.*=.*' => ["ab\nx=y\nz=\nw", [[3, 6], [7, 9]]],
      '.*=' => ["ab\ncd", []],
      '(?m).*=' => ["ab\nx=y", [[0, 5]]],
      '(?m).*=y' => ["ab\nx=", []],
    }.each do |source, (string, ranges)|
      regexp = new_regexp(source.b, ENC)
      regexp.program(ENC).upgrade
      assert_equal ranges, regexp.matches(string, ENC).map(&:range), source
    end
  end

  def test_searches_of_a_string_alone
    regexp = new_regexp('needle'.b, ENC)
    regexp.program(ENC).upgrade
    assert_equal [4, 10], regexp.search('nee needle', ENC)&.range
    assert_nil regexp.search('needl', ENC)
    regexp = new_regexp('needles?'.b, ENC)
    assert_equal [4, 10], regexp.search('nee needle', ENC)&.range
  end

  def test_single_character_set_at_different_offsets
    regexp = new_regexp('[a漢]'.b, ENC)
    regexp.program(ENC).upgrade
    assert regexp.match?(' xa', ENC, 1)
    assert regexp.match?(' 漢'.b, ENC, 1)
    refute regexp.match?('a界'.b, ENC, 1)
    refute regexp.match?('a', ENC, 1)
  end

  def test_existence_when_only_one_start_is_possible
    [
      ['\A[[:space:]]*\z', " \t", 0, true],
      ['\A[[:space:]]*\z', 'a  ', 0, false],
      ['\G(?:ab|cd)', 'xab', 1, true],
      ['\G(?:ab|cd)', 'xxab', 1, false],
      ['(?m).*foo', "x\nfoo", 1, true],
      ['(?m).*foo', "x\nbar", 1, false],
      ['[ab]\d', 'xxb1', 2, true],
      ['[ab]\d', 'xxb', 2, false],
    ].each do |source, string, start, expected|
      regexp = new_regexp(source.b, ENC)
      regexp.program(ENC).upgrade
      assert_equal expected, regexp.match?(string, ENC, start), source
    end
  end

  def test_search_after_a_failed_first_candidate
    regexp = new_regexp('([ab])\d'.b, ENC)
    regexp.program(ENC).upgrade
    assert regexp.match?('axxb1', ENC)
    assert_equal [[3, 5], [3, 4]], regexp.search('axxb1', ENC)&.to_a
    refute regexp.match?('axxbx', ENC)
    assert_nil regexp.search('axxbx', ENC)
  end

  def test_optional_prefix_at_a_fixed_position
    regexp = new_regexp('(-)?\d'.b, ENC)
    regexp.program(ENC).upgrade
    string = 'x-12'
    assert_nil regexp.match_at(string, ENC, 0)
    assert_equal [[1, 3], [1, 2]], regexp.match_at(string, ENC, 1)&.to_a
    assert_equal [[2, 3], nil], regexp.match_at(string, ENC, 2)&.to_a
    assert_nil regexp.match_at(string, ENC, string.bytesize)
  end

  def test_searches_of_a_grapheme_cluster_alone
    regexp = new_regexp('\X'.b, ENC)
    string = "a\r\né"
    assert_equal [[0, 1], [1, 3], [3, 6]], regexp.matches(string, ENC).map(&:range)
    assert_nil regexp.search(string, ENC, 6)
    assert regexp.match?(string, ENC, 5)
    refute regexp.match?(string, ENC, 6)
    captured = new_regexp('(\X)'.b, ENC)
    assert_equal [1, 3], captured.search(string, ENC, 1)&.range
    sjis = Naraku::Encoding::SHIFT_JIS
    regexp = new_regexp('\X'.b, sjis)
    assert_equal [[0, 2], [2, 4], [4, 6]], regexp.matches("\x82\xA0\r\n\x82\xA0".b, sjis).map(&:range)
  end

  NEEDS_BACKTRACKING = ['(?=ab)c', '(?!ab)c', '(?<=a)b', '(?>a*)b', '(a)\1', '(?~ab)', '(?<x>a|b\g<x>c)',
                        '(a)?(?(1)b|c)', '\X', '(a|)*'].freeze

  def test_no_backtrack_errors
    NEEDS_BACKTRACKING.each do |source|
      pattern = "(**no_backtrack)#{source}"
      error = assert_raises(Naraku::ParseError, source) { new_regexp(pattern.b, ENC).program(ENC) }
      assert_equal Naraku::ErrorCode::BACKTRACKING_REQUIRED, error.code, source
      assert_equal [0, pattern.bytesize], [error.offset, error.length], source
    end
  end

  def test_no_backtrack_linear_time
    ['(?:a{0,45}){0,45}', '(**no_backtrack)(?:a{0,45}){0,45}'].each do |source|
      program = compile_tree(source.b, Naraku.parse(source.b, ENC), ENC, max_linear_memo_keys_per_char: 512)
      assert_equal source.start_with?('(**no_backtrack)'), program.linear_time?, source
    end
    assert_predicate new_regexp('(**no_backtrack)a'.b, ENC), :linear_time?
  end

  def test_no_backtrack_of_the_host
    NEEDS_BACKTRACKING.each do |source|
      error = assert_raises(Naraku::ParseError, source) { new_regexp(source.b, ENC, no_backtrack: true).program(ENC) }
      assert_equal Naraku::ErrorCode::BACKTRACKING_REQUIRED, error.code, source
      assert_equal [0, source.bytesize], [error.offset, error.length], source
    end
    regexp = new_regexp('(?:a{0,45}){0,45}'.b, ENC, no_backtrack: true)
    assert_predicate regexp, :linear_time?
    assert_predicate new_regexp('(**no_backtrack)a'.b, ENC, no_backtrack: true), :linear_time?
  end

  def test_program_error_keeps_effective_pattern_limits
    source = '(*max_parse_depth=100)(**max_nfa_size=1)(**no_backtrack)[ab]{100}'.b
    limits = Naraku::PatternLimits.new(max_parse_depth: 10)
    regexp = new_regexp(source, ENC, limits:)
    error = assert_raises(Naraku::ParseError) { regexp.search('a', ENC) }
    assert_equal Naraku::ErrorCode::NFA_SIZE_LIMIT_EXCEEDED, error.code
    assert_equal limits.with(max_nfa_size: 1), error.limits
  end

  def test_must_be_memoizable_of_the_host
    error = assert_raises(Naraku::ParseError) { new_regexp('(a)\1'.b, ENC, must_be_memoizable: true).program(ENC) }
    assert_equal Naraku::ErrorCode::NOT_MEMOIZABLE, error.code
    assert_equal [0, 5], [error.offset, error.length]
    assert_predicate new_regexp(EXPONENTIAL.b, ENC, must_be_memoizable: true), :linear_time?
    assert_predicate new_regexp("(**must_be_memoizable)#{EXPONENTIAL}".b, ENC, must_be_memoizable: true), :linear_time?
  end

  STATE_SIZE = Naraku::Compiler::Runtime::NFA_STATE_SIZE

  # `a{100}` takes more than 100 states and fewer than 1000;
  # `(?:a{1000}){100}` takes more than the default.
  def test_max_nfa_size
    assert_equal 1 << 20, Naraku::PatternLimits::DEFAULT.max_nfa_size
    { 100 * STATE_SIZE => false, 1_000 * STATE_SIZE => true }.each do |size, nfa|
      if nfa
        refute_nil compile('(**no_backtrack)a{100}', max_nfa_size: size)
      else
        refute_predicate compile('a{100}', max_nfa_size: size), :nfa?, size
        assert_too_large('(**no_backtrack)a{100}', max_nfa_size: size)
        limits = Naraku::PatternLimits.new(max_nfa_size: size)
        refute_predicate new_regexp('a{100}'.b, ENC, limits:).program(ENC), :nfa?, size
      end
    end
    refute_predicate compile('(?:a{1000}){100}'), :nfa?
    assert_too_large('(**no_backtrack)(?:a{1000}){100}')
    error = assert_raises(Naraku::ParseError) { compile('(**no_backtrack)(?:a{1000}){100}(?=ab)') }
    assert_equal Naraku::ErrorCode::BACKTRACKING_REQUIRED, error.code, 'a construction needing backtracking first'
    source = '(**no_backtrack)a{100}'
    limits = Naraku::PatternLimits.new(max_nfa_size: 100 * STATE_SIZE)
    error = assert_raises(Naraku::ParseError) { new_regexp(source.b, ENC, limits:).program(ENC) }
    assert_equal Naraku::ErrorCode::NFA_SIZE_LIMIT_EXCEEDED, error.code
  end

  # The least sizes, in states, with which the repetitions are made.
  def test_max_nfa_size_of_counted_repetitions
    { 'a{100}' => 304, 'x{1,100}' => 401, '(?:ab|c){3,50}' => 495, '(?:a{2,3}b){4,6}' => 60, '(?:a*){3,5}' => 45 }
      .each do |pattern, states|
        source = "(**no_backtrack)#{pattern}"
        refute_nil compile(source, max_nfa_size: states * STATE_SIZE), pattern
        assert_too_large(source, max_nfa_size: (states - 1) * STATE_SIZE)
      end
  end

  def test_max_nfa_size_lowered_by_the_pattern
    # The limits of the host and of the pattern, in states.
    { [1_000, 100] => false, [100, 1_000] => false, [1_000, 2_000] => true, [nil, 100] => false, [nil, 1_000] => true,
      [nil, 0] => false }.each do |(host, written), nfa|
      host &&= host * STATE_SIZE
      written *= STATE_SIZE
      limit = { max_nfa_size: host }.compact
      source = "(**max_nfa_size=#{written})a{100}"
      if nfa
        refute_nil compile("(**no_backtrack)#{source}", **limit), "#{host} and #{written}"
      else
        refute_predicate compile(source, **limit), :nfa?, "#{host} and #{written}"
        assert_too_large("(**no_backtrack)#{source}", **limit)
      end
    end
    string = "x#{'ab' * 50}y"
    [100 * STATE_SIZE, 1_000 * STATE_SIZE].each do |written|
      regexp = new_regexp("(**max_nfa_size=#{written})[ab]{100}".b, ENC)
      regexp.program(ENC).upgrade
      assert_equal [1, 101], regexp.search(string, ENC)&.range, written
    end
    source = "(**max_nfa_size=#{100 * STATE_SIZE})(**no_backtrack)[ab]{100}"
    error = assert_raises(Naraku::ParseError) { new_regexp(source.b, ENC).program(ENC) }
    assert_equal Naraku::ErrorCode::NFA_SIZE_LIMIT_EXCEEDED, error.code
  end

  def test_must_be_memoizable
    ['(a)\1', '(?~ab)', '(?<x>a|b\g<x>c)'].each do |source|
      refute_predicate new_regexp(source.b, ENC), :linear_time?, source
      pattern = "(**must_be_memoizable)#{source}"
      error = assert_raises(Naraku::ParseError, source) { new_regexp(pattern.b, ENC).program(ENC) }
      assert_equal Naraku::ErrorCode::NOT_MEMOIZABLE, error.code, source
      assert_equal [0, pattern.bytesize], [error.offset, error.length], source
    end
    [EXPONENTIAL, 'a', "\\A#{'(?:ab|cd)' * 513}e"].each do |source|
      %w[auto keep_all evict none].each do |strategy|
        regexp = new_regexp("(**must_be_memoizable)(**memo_table=#{strategy})#{source}".b, ENC)
        assert_predicate regexp, :linear_time?, source
      end
    end
    source = "(**must_be_memoizable)\\A#{'(?:ab|cd)' * 513}e".b
    error = assert_raises(Naraku::ParseError) do
      compile_tree(source, Naraku.parse(source, ENC), ENC, max_linear_memo_keys_per_char: 512)
    end
    assert_equal Naraku::ErrorCode::NOT_MEMOIZABLE, error.code
  end

  def test_error_codes
    {
      BACKTRACKING_REQUIRED: 'the pattern needs backtracking, which (**no_backtrack) forbids',
      NOT_MEMOIZABLE: 'the pattern cannot be memoized so that linear_time? is true, as (**must_be_memoizable) requires',
      NFA_SIZE_LIMIT_EXCEEDED: 'NFA size limit exceeded under (**no_backtrack)',
    }.each do |name, message|
      assert_equal message, Naraku::Error.from_code(Naraku::ErrorCode.const_get(name)).message, name
    end
  end

  private

  def compile(source, max_nfa_size: Naraku::PatternLimits::DEFAULT.max_nfa_size, **)
    compile_tree(source.b, Naraku.parse(source.b, ENC, limits: Naraku::PatternLimits.new(max_nfa_size:)), ENC, **)
  end

  def visits_or_error(prog, string)
    prog.engine = :backtrack
    prog.memo_mode = :always
    assert_nil prog.search(string, 0)
    prog.memo_visits
  rescue Naraku::Error => e
    e.message
  end

  def range_and_visits(source, strategy, stack_size, string)
    prog = compile(source, match_limits: DEFAULTS.with(max_match_stack_size: stack_size),
                           match_options: { memo_table: strategy })
    prog.engine = :backtrack
    prog.memo_mode = :always
    begin
      [prog.match_at(string, 0)&.first&.first(2), prog.memo_visits]
    rescue Naraku::Error => e
      [e.message, prog.memo_visits]
    end
  end

  def engines_of(regexp, string)
    engines = []
    regexp.search(string, ENC)
    engines.concat(regexp.program(ENC).engines_used)
    (0..string.bytesize).each do |pos|
      regexp.match_at(string, ENC, pos)
      engines.concat(regexp.program(ENC).engines_used)
    end
    engines.uniq
  end

  def assert_too_large(source, **)
    error = assert_raises(Naraku::ParseError, source) { compile(source, **) }
    assert_equal Naraku::ErrorCode::NFA_SIZE_LIMIT_EXCEEDED, error.code, source
  end

  def assert_stops(message, &)
    error = assert_raises(Naraku::Error, &)
    assert_equal message, error.message
  end
end

NarakuImplementations.test_classes(EngineExecutionSettingsTest)
