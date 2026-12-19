# frozen_string_literal: true

require_relative '../test_helper'

# The fake clock goes on by a step at each call: with a timeout of 1
# nanosecond, the second interrupt point is past the deadline.
module EngineTimeoutTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  TIMEOUT = 'the matching ran longer than its timeout'
  INTERRUPTED = 'the matching was interrupted'

  CLOCK_STEP = 1_000_000

  # The bytes that the scans of a prefilter read between two interrupt points.
  SCAN_BYTES = 4 << 20

  LONG_MATCHINGS = [
    [:backtrack, '\A(?:ab|a)*c', 'a' * 100_000],
    [:backtrack, '\A[a-z]*\d', 'a' * 100_000, :loop_set],
    [:backtrack, '\A(a{1000})(?:\1)*b', 'a' * 100_000, :back_ref],
    [:backtrack, '(?i)\A(a{1000})(?:\1)*b', 'a' * 100_000, :back_ref_fold],
    [:pike, '\A[a-z]*\d', 'a' * 100_000],
    [:dfa, '\A[a-z]*\d', 'a' * (1 << 20)],
  ].freeze

  # A pattern, its match, and the byte of the strings around it.
  SCANNED = [
    ['needle', 'needle', 'x'], ['needle', 'needle', 'l'], ['apple|banana|cherry', 'banana', 'x'],
    ['a[bc]d', 'acd', 'x'], ['(?i)straße', 'STRASSE', 'x'], ['[ab]...', 'b---', 'x']
  ].freeze

  SCANNING_ENGINES = %i[backtrack pike dfa].freeze

  def test_default_clock_measures_elapsed_time
    prog = program('\A[a-z]*\d', :backtrack)
    prog.match_limits = prog.match_limits.with(match_timeout_ns: 5_000_000)
    calls = 0
    prog.define_singleton_method(:interrupt?) do
      calls += 1
      sleep 0.01 if calls == 2
      calls > 2
    end
    prog.interrupt_after = 2
    error = assert_raises(Naraku::Error) { prog.match_at('a' * 100_000, 0) }
    assert_equal Naraku::ErrorCode::MATCH_TIMEOUT, error.code
    assert_equal 2, calls
  end

  def test_timeout_of_each_engine
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      prog.clock_step = CLOCK_STEP
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      assert_stops(TIMEOUT, engine, source) { prog.match_at(string, 0) }
      assert_equal 2, prog.clock_calls, "#{engine} #{source}"
    end
  end

  def test_timeout_of_the_scans
    SCANNED.each do |source, _, filler|
      string = filler * (3 * SCAN_BYTES)
      SCANNING_ENGINES.each do |engine|
        prog = program(source, engine)
        prog.clock_step = CLOCK_STEP
        prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
        assert_stops(TIMEOUT, engine, "#{source} in #{filler}") { prog.search(string, 0) }
        assert_equal 2, prog.clock_calls, "#{engine} #{source} in #{filler}"
      end
    end
  end

  def test_scans_in_pieces
    SCANNED.each do |source, match, filler|
      SCANNING_ENGINES.each do |engine|
        prog = program(source, engine)
        prog.clock_step = 1
        prog.match_limits = prog.match_limits.with(match_timeout_ns: 1 << 40)
        name = "#{engine} #{source} in #{filler}"
        ((SCAN_BYTES - match.bytesize - 1)..(SCAN_BYTES + 1)).each do |at|
          string = "#{filler * at}#{match}#{filler * 10}"
          assert_equal [at, at + match.bytesize], range(prog.search(string, 0)), "#{name} at #{at}"
        end
        assert_operator prog.clock_calls, :>, 0, name
      end
    end
  end

  def test_interrupt_of_each_engine
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      prog.interrupt_after = 1
      assert_stops(INTERRUPTED, engine, source) { prog.match_at(string, 0) }
      assert_equal 2, prog.interrupt_calls, "#{engine} #{source}"
    end
  end

  def test_settings_changed_after_a_search
    %i[backtrack pike].each do |engine|
      string = "x#{'a' * 100_000}"
      prog = program('x|[a-z]*\\d', engine)
      previous = prog.search(string, 0)
      prog.interrupt_after = 1
      assert_stops(INTERRUPTED, engine, 'search_next') { prog.search_next(string, previous) }
      prog.interrupt_after = nil
      prog.search(string, 0)
      prog.clock_step = CLOCK_STEP
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      assert_stops(TIMEOUT, engine, 'search_again') { prog.search_again(string, 1, 1) }
    end
  end

  def test_settings_changed_during_a_search
    %i[backtrack pike].each do |engine|
      string = 'a' * 100_000
      prog = program('\A[a-z]*\d', engine)
      calls = 0
      prog.define_singleton_method(:interrupt?) do
        calls += 1
        if calls == 1
          self.interrupt_after = nil
          self.clock_step = nil
          GC.start
        end
        false
      end
      prog.interrupt_after = 1
      prog.clock_step = CLOCK_STEP
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      assert_nil prog.search(string, 0)
      assert_operator calls, :>, 1
      previous_calls = calls
      assert_nil prog.search_again(string, 0, 0)
      assert_equal previous_calls, calls
    end
  end

  def test_search_in_a_callback_of_a_search
    %i[backtrack pike].each do |engine|
      string = "#{'a' * 100_000}1"
      prog = program('\A[a-z]*\d', engine)
      inner = nil
      calls = 0
      prog.define_singleton_method(:interrupt?) do
        calls += 1
        if calls == 1
          inner = search('b2', 0)
          GC.start
        end
        false
      end
      prog.interrupt_after = 1
      assert_equal [[0, 100_001], 0], prog.search(string, 0)
      assert_equal [[0, 2], 0], inner
      assert_operator calls, :>, 1
    end
  end

  def test_interrupt_of_the_scans
    SCANNED.each do |source, _, filler|
      string = filler * (3 * SCAN_BYTES)
      SCANNING_ENGINES.each do |engine|
        prog = program(source, engine)
        prog.interrupt_after = 1
        assert_stops(INTERRUPTED, engine, "#{source} in #{filler}") { prog.search(string, 0) }
        assert_equal 2, prog.interrupt_calls, "#{engine} #{source} in #{filler}"
      end
    end
  end

  def test_instructions_of_the_long_matchings
    LONG_MATCHINGS.each do |_, source, _, insn|
      assert_includes insn_names(source), insn, source if insn
    end
  end

  def test_prefilters_of_the_scans
    runtime = Naraku::Compiler::Runtime
    literal = [runtime::PREFILTER_LITERAL, false]
    table = [runtime::PREFILTER_NONE, true]
    literals = [runtime::PREFILTER_LITERALS, false]
    expected = [literal, literal, literals, [runtime::PREFILTER_SETS, false], literals, table]
    actual = SCANNED.map do |source, _|
      kind, _, _, _, _, _, flags = lower(source)[-2]
      [kind, flags.anybits?(runtime::PREFILTER_HEAD)]
    end
    assert_equal expected, actual
    args = lower('needle')
    _, str, offset, offset2 = args[-2]
    assert_equal %w[l d], [args[1][str][offset], args[1][str][offset2]]
  end

  def test_stops_between_the_tries
    string = '1 ' * 300_000
    %i[backtrack pike dfa].each do |engine|
      prog = program('\B\d', engine)
      prog.clock_step = CLOCK_STEP
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      assert_stops(TIMEOUT, engine, 'between the tries') { prog.search(string, 0) }
      assert_equal 2, prog.clock_calls, engine
      prog.clock_step = nil
      prog.interrupt_after = 1
      assert_stops(INTERRUPTED, engine, 'between the tries') { prog.search(string, 0) }
      assert_equal 2, prog.interrupt_calls, engine
    end
  end

  def test_quick_matching
    %i[backtrack pike dfa].each do |engine|
      prog = program('a[bc]d|needle', engine)
      prog.clock_step = CLOCK_STEP
      prog.interrupt_after = 0
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      assert_equal [3, 6], range(prog.search('xx acd needle', 0)), engine
      assert_equal [3, 6], range(prog.match_at('xx acd needle', 3)), engine
      assert_equal 0, prog.clock_calls, engine
      assert_equal 0, prog.interrupt_calls, engine
    end
  end

  def test_no_timeout
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      prog.clock_step = nil
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      assert_nil prog.match_at(string, 0), "#{engine} #{source} without a clock"
      prog.clock_step = CLOCK_STEP
      prog.match_limits = prog.match_limits.with(match_timeout_ns: nil)
      assert_nil prog.match_at(string, 0), "#{engine} #{source} without a timeout"
      assert_equal 0, prog.clock_calls, "#{engine} #{source}"
    end
  end

  def test_limits_of_the_program_and_of_the_state
    defaults = compile('\A[a-z]*\d').match_limits
    assert_nil defaults.match_timeout_ns
    prog = compile('\A[a-z]*\d', match_limits: defaults.with(match_timeout_ns: 1, max_memo_table_size: 1 << 20))
    assert_equal defaults.with(match_timeout_ns: 1, max_memo_table_size: 1 << 20), prog.match_limits
    string = 'a' * 100_000
    prog.engine = :backtrack
    prog.clock_step = CLOCK_STEP
    assert_stops(TIMEOUT, :backtrack, 'the limits of the program') { prog.match_at(string, 0) }
    prog.match_limits = prog.match_limits.with(match_timeout_ns: nil)
    assert_nil prog.match_at(string, 0), 'the limits of the state'
    prog.match_limits = nil
    assert_stops(TIMEOUT, :backtrack, 'the limits of the program again') { prog.match_at(string, 0) }
  end

  def test_state_after_a_stop
    string = "#{'a' * 100_000}c"
    %i[always never].each do |memo_mode|
      prog = program('\A(?:ab|a)*c', :backtrack)
      prog.memo_mode = memo_mode
      prog.clock_step = CLOCK_STEP
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      assert_stops(TIMEOUT, :backtrack, memo_mode) { prog.search(string, 0) }
      prog.clock_step = nil
      assert_equal [0, string.bytesize], range(prog.search_again(string, 0, 0)), memo_mode
      assert_equal [0, string.bytesize], range(prog.search(string, 0)), memo_mode
    end
  end

  class Raised < StandardError; end

  def test_clock_that_raises
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      calls = 0
      prog.match_limits = prog.match_limits.with(match_timeout_ns: 1)
      prog.define_singleton_method(:tick) { raise Raised, (calls += 1).to_s }
      prog.clock_step = CLOCK_STEP
      error = assert_raises(Raised, "#{engine} #{source}") { prog.match_at(string, 0) }
      assert_equal '1', error.message, "#{engine} #{source}"
      assert_equal 1, calls, "#{engine} #{source}"
      prog.clock_step = nil
      assert_nil prog.match_at(string, 0), "#{engine} #{source} after the exception"
    end
  end

  def test_interrupt_check_that_raises
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      calls = 0
      prog.define_singleton_method(:interrupt?) { raise Raised, (calls += 1).to_s }
      prog.interrupt_after = 0
      error = assert_raises(Raised, "#{engine} #{source}") { prog.match_at(string, 0) }
      assert_equal '1', error.message, "#{engine} #{source}"
      assert_equal 1, calls, "#{engine} #{source}"
      prog.interrupt_after = nil
      assert_nil prog.match_at(string, 0), "#{engine} #{source} after the exception"
    end
  end

  def test_error_codes
    assert_equal TIMEOUT, Naraku::Error.from_code(Naraku::ErrorCode::MATCH_TIMEOUT).message
    assert_equal INTERRUPTED, Naraku::Error.from_code(Naraku::ErrorCode::MATCH_INTERRUPTED).message
  end

  private

  def range(result) = result&.first&.first(2)

  def compile(source, **)
    compile_tree(source.b, Naraku.parse(source.b, ENC), ENC, **)
  end

  def lower(source) = lower_tree(source.b, Naraku.parse(source.b, ENC), ENC)

  def insn_names(source) = lower(source)[0].each_slice(4).map { Naraku::Program::INSNS[it[0]][0] }.uniq

  def program(source, engine)
    prog = compile(source)
    prog.engine = engine
    assert(prog.nfa?, source) if engine == :pike
    assert(prog.dfa?, source) if engine == :dfa
    prog
  end

  def assert_stops(message, engine, source, &)
    error = assert_raises(Naraku::Error, "#{engine} #{source}", &)
    assert_equal message, error.message, "#{engine} #{source}"
  end
end

NarakuImplementations.test_classes(EngineTimeoutTest)
