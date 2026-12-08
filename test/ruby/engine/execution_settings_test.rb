# frozen_string_literal: true

require_relative '../test_helper'

module EngineExecutionSettingsTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  DEFAULTS = Naraku::Program::DEFAULT_MATCH_LIMITS

  TIMEOUT = 'the matching ran longer than its timeout'
  STACK_LIMIT = 'the matching used more stack than its limit'
  MEMO_LIMIT = 'the matching used more memo table than its limit'

  LIMIT_SWITCHES = {
    max_match_stack_size: ->(n) { "(**max_match_stack_size=#{n})" },
    max_memo_table_size: ->(n) { "(**max_memo_table_size=#{n})" },
    max_dfa_cache_size: ->(n) { "(**max_dfa_cache_size=#{n})" },
    match_timeout_ns: ->(n) { format('(*timeout=%d.%09d)', n / 1_000_000_000, n % 1_000_000_000) },
  }.freeze

  def test_limits_lowered_by_the_pattern
    LIMIT_SWITCHES.each do |field, switch|
      host = 1_000_000
      { 999_999 => 999_999, 1_000_001 => host, 1 => 1 }.each do |written, expected|
        prog = compile("#{switch.call(written)}a", match_limits: { field => host })
        assert_equal DEFAULTS.merge(field => expected), prog.match_limits, "#{field}: #{written} written"
      end
      prog = compile("#{switch.call(1_000)}a")
      assert_equal DEFAULTS.merge(field => [DEFAULTS[field], 1_000].min), prog.match_limits, field
    end
  end

  def test_timeout_of_the_host_of_zero
    prog = compile('(*timeout=2.5)a', match_limits: { match_timeout_ns: 0 })
    assert_equal 2_500_000_000, prog.match_limits[:match_timeout_ns]
    assert_equal 0, compile('a', match_limits: { match_timeout_ns: 0 }).match_limits[:match_timeout_ns]
    assert_equal 2_500_000_000, new_regexp('(*timeout=2.5)a'.b, ENC).program.match_limits[:match_timeout_ns]
  end

  def test_limits_of_a_matching
    string = 'a' * 100_000
    prog = compile('(*timeout=0.000000001)\A[a-z]*\d')
    prog.engine = :backtrack
    assert_stops(TIMEOUT) { prog.match_at(string, 0) }
    prog.match_limits = { match_timeout_ns: 1 << 40 }
    assert_nil prog.match_at(string, 0)
    prog.match_limits = nil
    assert_stops(TIMEOUT) { prog.match_at(string, 0) }

    prog = compile('(**max_match_stack_size=4096)\A(a|b)*c')
    prog.engine = :backtrack
    assert_stops(STACK_LIMIT) { prog.match_at(string, 0) }
    prog.match_limits = { max_match_stack_size: 64 << 20 }
    assert_nil prog.match_at(string, 0)
  end

  def test_memo_table_of_the_program
    strategies = %i[auto keep_all evict none]
    strategies.each do |strategy|
      [nil, *strategies].each do |host|
        options = host && { memo_table: host }
        prog = compile("(**memo_table=#{strategy})a", match_options: options)
        assert_equal({ memo_table: strategy }, prog.match_options, "#{strategy} over #{host.inspect}")
      end
      prog = compile('a', match_options: { memo_table: strategy })
      assert_equal({ memo_table: strategy }, prog.match_options, "#{strategy} of the host")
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
                       match_limits: limit && { max_memo_table_size: limit })
        prog.match_limits = { match_timeout_ns: 100_000_000 }
        name = "#{strategy} within #{limit.inspect}"
        assert_equal result, visits_or_error(prog, 'a' * 300), name
      end
    end
    { auto: MEMO_LIMIT, keep_all: MEMO_LIMIT, evict: 0, none: 0 }.each do |strategy, result|
      prog = compile("(**memo_table=#{strategy})#{EXPONENTIAL}", match_limits: { max_memo_table_size: 0 })
      assert_equal result, visits_or_error(prog, 'a' * 16), strategy
    end
  end

  def test_memo_table_auto
    source = '\A(?:a|aa)*(a)\1b'
    refute_predicate new_regexp(source.b, ENC), :linear_time?
    { auto: 0, keep_all: MEMO_LIMIT, evict: 0 }.each do |strategy, result|
      prog = compile(source, match_limits: { max_memo_table_size: 0 }, match_options: { memo_table: strategy })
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
    { '\A(?>[ab]*)c' => [true, %i[none evict]], '\A(?>[ab]*)c()\1' => [false, %i[none evict auto]] }
      .each do |source, (linear, strategies)|
        assert_equal linear, new_regexp(source.b, ENC).linear_time?, source
        strategies.each do |strategy|
          assert_equal [0, 1001], range_and_visits(source, strategy, 8192, string).first, "#{source}, #{strategy}, 8192"
        end
      end
  end

  def test_memo_table_of_a_matching
    prog = compile("(**memo_table=keep_all)#{EXPONENTIAL}", match_limits: { max_memo_table_size: 0 })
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
      prog = compile(source, match_limits: { max_memo_table_size: 0 })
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
      limits = limit ? { match_limits: { max_memo_table_size: limit } } : {}
      prog = compile('\A.*(?~a.*b)c', **limits)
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
      regexp = new_regexp(source.b, ENC)
      assert_includes engines_of(regexp, string), :backtrack, source
      regexp = new_regexp("(**no_backtrack)#{source}".b, ENC)
      assert_predicate regexp.program(ENC), :nfa?, source
      refute_includes engines_of(regexp, string), :backtrack, source
      expected = new_regexp(source.b, ENC).matches(string, ENC).map(&:to_a)
      assert_equal expected, regexp.matches(string, ENC).map(&:to_a), source
      regexp.dfa_cache_size = 1
      refute_includes engines_of(regexp, string), :backtrack, "#{source} with a small DFA cache"
      assert_equal expected, regexp.matches(string, ENC).map(&:to_a), "#{source} with a small DFA cache"
    end
    regexp = new_regexp('[ab]*c'.b, ENC)
    regexp.dfa_cache_size = 1
    assert_equal [0, 2001], regexp.search("#{'ab' * 1000}c", ENC)&.range
    assert_equal %i[backtrack dfa], regexp.program(ENC).engines_used, 'after the DFA gave up'
    regexp = new_regexp('(**no_backtrack)[ab]*c'.b, ENC)
    assert_equal [0, 2001], regexp.search("#{'ab' * 1000}c", ENC)&.range
    assert_equal %i[dfa], regexp.program(ENC).engines_used
    regexp.dfa_cache_size = 1
    assert_equal [0, 2001], regexp.search("#{'ab' * 1000}c", ENC)&.range
    assert_equal %i[pike dfa], regexp.program(ENC).engines_used, 'after the DFA gave up'
  end

  NEEDS_BACKTRACKING = ['(?=ab)c', '(?!ab)c', '(?<=a)b', '(?>a*)b', '(a)\1', '(?~ab)', '(?<x>a|b\g<x>c)',
                        '(a)?(?(1)b|c)', '\X', '(a|)*'].freeze

  def test_no_backtrack_errors
    NEEDS_BACKTRACKING.each do |source|
      refute_predicate new_regexp(source.b, ENC).program, :nfa?, source
      pattern = "(**no_backtrack)#{source}"
      error = assert_raises(Naraku::ParseError, source) { new_regexp(pattern.b, ENC) }
      assert_equal Naraku::ErrorCode::BACKTRACKING_REQUIRED, error.code, source
      assert_equal [0, pattern.bytesize], [error.offset, error.length], source
    end
  end

  def test_no_backtrack_linear_time
    refute_predicate new_regexp('(?:a{0,45}){0,45}'.b, ENC), :linear_time?
    assert_predicate new_regexp('(**no_backtrack)(?:a{0,45}){0,45}'.b, ENC), :linear_time?
    assert_predicate new_regexp('(**no_backtrack)a'.b, ENC), :linear_time?
  end

  def test_no_backtrack_of_the_host
    NEEDS_BACKTRACKING.each do |source|
      error = assert_raises(Naraku::ParseError, source) { new_regexp(source.b, ENC, no_backtrack: true) }
      assert_equal Naraku::ErrorCode::BACKTRACKING_REQUIRED, error.code, source
      assert_equal [0, source.bytesize], [error.offset, error.length], source
    end
    regexp = new_regexp('(?:a{0,45}){0,45}'.b, ENC, no_backtrack: true)
    assert_predicate regexp, :linear_time?
    assert_predicate regexp.program(ENC), :nfa?
    assert_predicate new_regexp('(**no_backtrack)a'.b, ENC, no_backtrack: true), :linear_time?
  end

  def test_must_be_memoizable_of_the_host
    error = assert_raises(Naraku::ParseError) { new_regexp('(a)\1'.b, ENC, must_be_memoizable: true) }
    assert_equal Naraku::ErrorCode::NOT_MEMOIZABLE, error.code
    assert_equal [0, 5], [error.offset, error.length]
    assert_predicate new_regexp(EXPONENTIAL.b, ENC, must_be_memoizable: true), :linear_time?
    assert_predicate new_regexp("(**must_be_memoizable)#{EXPONENTIAL}".b, ENC, must_be_memoizable: true), :linear_time?
  end

  STATE_SIZE = Naraku::Internal::NFA_STATE_SIZE

  # `a{100}` takes more than 100 states and fewer than 1000;
  # `(?:a{1000}){100}` takes more than the default.
  def test_max_nfa_size
    assert_equal 1 << 20, Naraku::PatternLimits::DEFAULT.max_nfa_size
    { 100 * STATE_SIZE => false, 1_000 * STATE_SIZE => true }.each do |size, nfa|
      assert_equal nfa, compile('a{100}', max_nfa_size: size).nfa?, size
      if nfa
        assert_predicate compile('(**no_backtrack)a{100}', max_nfa_size: size), :nfa?
      else
        assert_too_large('(**no_backtrack)a{100}', max_nfa_size: size)
      end
      limits = Naraku::PatternLimits.new(max_nfa_size: size)
      assert_equal nfa, new_regexp('a{100}'.b, ENC, limits:).program(ENC).nfa?, size
    end
    refute_predicate compile('(?:a{1000}){100}'), :nfa?
    assert_too_large('(**no_backtrack)(?:a{1000}){100}')
    error = assert_raises(Naraku::ParseError) { compile('(**no_backtrack)(?:a{1000}){100}(?=ab)') }
    assert_equal Naraku::ErrorCode::BACKTRACKING_REQUIRED, error.code, 'a construction needing backtracking first'
    source = '(**no_backtrack)a{100}'
    limits = Naraku::PatternLimits.new(max_nfa_size: 100 * STATE_SIZE)
    error = assert_raises(Naraku::ParseError) { new_regexp(source.b, ENC, limits:) }
    assert_equal Naraku::ErrorCode::NFA_SIZE_LIMIT_EXCEEDED, error.code
  end

  def test_max_nfa_size_lowered_by_the_pattern
    # The limits of the host and of the pattern, in states.
    { [1_000, 100] => false, [100, 1_000] => false, [1_000, 2_000] => true, [nil, 100] => false, [nil, 1_000] => true,
      [nil, 0] => false }.each do |(host, written), nfa|
      host &&= host * STATE_SIZE
      written *= STATE_SIZE
      limit = { max_nfa_size: host }.compact
      source = "(**max_nfa_size=#{written})a{100}"
      assert_equal nfa, compile(source, **limit).nfa?, "#{host} and #{written}"
      if nfa
        assert_predicate compile("(**no_backtrack)#{source}", **limit), :nfa?, "#{host} and #{written}"
      else
        assert_too_large("(**no_backtrack)#{source}", **limit)
      end
    end
    string = "x#{'ab' * 50}y"
    { 100 * STATE_SIZE => %i[backtrack], 1_000 * STATE_SIZE => %i[dfa] }.each do |written, engines|
      regexp = new_regexp("(**max_nfa_size=#{written})[ab]{100}".b, ENC)
      assert_equal [1, 101], regexp.search(string, ENC)&.range, written
      assert_equal engines, regexp.program(ENC).engines_used, written
    end
    source = "(**max_nfa_size=#{100 * STATE_SIZE})(**no_backtrack)[ab]{100}"
    error = assert_raises(Naraku::ParseError) { new_regexp(source.b, ENC) }
    assert_equal Naraku::ErrorCode::NFA_SIZE_LIMIT_EXCEEDED, error.code
  end

  def test_must_be_memoizable
    ['(a)\1', '(?~ab)', '(?<x>a|b\g<x>c)', "\\A#{'(?:ab|cd)' * 513}e"].each do |source|
      refute_predicate new_regexp(source.b, ENC), :linear_time?, source
      pattern = "(**must_be_memoizable)#{source}"
      error = assert_raises(Naraku::ParseError, source) { new_regexp(pattern.b, ENC) }
      assert_equal Naraku::ErrorCode::NOT_MEMOIZABLE, error.code, source
      assert_equal [0, pattern.bytesize], [error.offset, error.length], source
    end
    [EXPONENTIAL, 'a', "\\A#{'(?:ab|cd)' * 512}e"].each do |source|
      %w[auto keep_all evict none].each do |strategy|
        regexp = new_regexp("(**must_be_memoizable)(**memo_table=#{strategy})#{source}".b, ENC)
        assert_predicate regexp, :linear_time?, source
      end
    end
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
    prog = compile(source, match_limits: stack_size && { max_match_stack_size: stack_size },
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
