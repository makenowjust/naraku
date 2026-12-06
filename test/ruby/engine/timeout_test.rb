# frozen_string_literal: true

require_relative '../test_helper'

# The timeouts and the interrupts of the matchings: each engine (the virtual
# machine, by its backtracks, by the runs of its loops of a character and by
# its back references, the Pike VM and the DFA) and the scans of the
# prefilters stop at a check point after the timeout by the clock, or when
# the interrupt check says so, and the state can be used again after it. The
# clock is a fake one whose time goes on by a step at each call: with a
# timeout of 1 nanosecond, the first check point sets the deadline, and the
# second one is past it. A matching that ends before its first check point
# reads no clock, and there is no timeout without a clock.
module EngineTimeoutTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  TIMEOUT = 'the matching ran longer than its timeout'
  INTERRUPTED = 'the matching was interrupted'

  # The step of the fake clock: a millisecond.
  CLOCK_STEP = 1_000_000

  # The bytes that the scans of a prefilter read between two check points.
  SCAN_BYTES = 4 << 20

  # Matchings from the start of a long string (by `match_at`, without a
  # prefilter) that the engines take some check points for, and their
  # engine: the virtual machine through its backtracks (an iteration of
  # `ab` fails at each `a`), through the run of a loop of a character, and
  # through the bytes that its back references read (in few iterations),
  # the Pike VM and the DFA.
  LONG_MATCHINGS = [
    [:backtrack, '\A(?:ab|a)*c', 'a' * 100_000],
    [:backtrack, '\A[a-z]*\d', 'a' * 100_000],
    [:backtrack, '\A(a{1000})(?:\1)*b', 'a' * 100_000],
    [:backtrack, '(?i)\A(a{1000})(?:\1)*b', 'a' * 100_000],
    [:pike, '\A[a-z]*\d', 'a' * 100_000],
    [:dfa, '\A[a-z]*\d', 'a' * (1 << 20)],
  ].freeze

  # Patterns whose searches scan for a needle or the bytes of a table first,
  # a match of each, and the byte of the strings around it: a literal, by
  # the pair of its rarest bytes, where the first of them is rare (`l` of
  # `needle` in `x`, by that byte) and where it is common (in `l`, by the
  # pair), literals, sets, a table (with the case folding), and the table of
  # the first bytes of literals of one byte each.
  SCANNED = [
    ['needle', 'needle', 'x'], ['needle', 'needle', 'l'], ['apple|banana|cherry', 'banana', 'x'],
    ['a[bc]d', 'acd', 'x'], ['(?i)straße', 'STRASSE', 'x'], ['[ab]...', 'b---', 'x']
  ].freeze

  # The engines that search with the prefilters.
  SCANNING_ENGINES = %i[backtrack pike dfa].freeze

  def test_timeout_of_each_engine
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      prog.clock_step = CLOCK_STEP
      prog.match_limits = { match_timeout_ns: 1 }
      assert_stops(TIMEOUT, engine, source) { prog.match_at(string, 0, 0) }
      assert_equal 2, prog.clock_calls, "#{engine} #{source}"
    end
  end

  def test_timeout_of_the_scans
    SCANNED.each do |source, _, filler|
      string = filler * (3 * SCAN_BYTES)
      SCANNING_ENGINES.each do |engine|
        prog = program(source, engine)
        prog.clock_step = CLOCK_STEP
        prog.match_limits = { match_timeout_ns: 1 }
        assert_stops(TIMEOUT, engine, "#{source} in #{filler}") { prog.search(string, 0, 0) }
        assert_equal 2, prog.clock_calls, "#{engine} #{source} in #{filler}"
      end
    end
  end

  # The scans read the string in pieces between the check points: a match
  # across the end of the first piece is found, and the scans that read past
  # it reach a check point.
  def test_scans_in_pieces
    SCANNED.each do |source, match, filler|
      SCANNING_ENGINES.each do |engine|
        prog = program(source, engine)
        prog.clock_step = 1
        prog.match_limits = { match_timeout_ns: 1 << 40 }
        name = "#{engine} #{source} in #{filler}"
        ((SCAN_BYTES - match.bytesize - 1)..(SCAN_BYTES + 1)).each do |at|
          string = "#{filler * at}#{match}#{filler * 10}"
          assert_equal [at, at + match.bytesize], range(prog.search(string, 0, 0)), "#{name} at #{at}"
        end
        assert_operator prog.clock_calls, :>, 0, name
      end
    end
  end

  def test_interrupt_of_each_engine
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      prog.interrupt_after = 1
      assert_stops(INTERRUPTED, engine, source) { prog.match_at(string, 0, 0) }
      assert_equal 2, prog.interrupt_calls, "#{engine} #{source}"
    end
  end

  def test_interrupt_of_the_scans
    SCANNED.each do |source, _, filler|
      string = filler * (3 * SCAN_BYTES)
      SCANNING_ENGINES.each do |engine|
        prog = program(source, engine)
        prog.interrupt_after = 1
        assert_stops(INTERRUPTED, engine, "#{source} in #{filler}") { prog.search(string, 0, 0) }
        assert_equal 2, prog.interrupt_calls, "#{engine} #{source} in #{filler}"
      end
    end
  end

  # A search of a long string whose tries end at once (`\B` does not hold
  # before a digit after a space): the engines reach their check points
  # between the tries too, where the Pike VM has no thread.
  def test_stops_between_the_tries
    string = '1 ' * 300_000
    %i[backtrack pike dfa].each do |engine|
      prog = program('\B\d', engine)
      prog.clock_step = CLOCK_STEP
      prog.match_limits = { match_timeout_ns: 1 }
      assert_stops(TIMEOUT, engine, 'between the tries') { prog.search(string, 0, 0) }
      assert_equal 2, prog.clock_calls, engine
      prog.clock_step = nil
      prog.interrupt_after = 1
      assert_stops(INTERRUPTED, engine, 'between the tries') { prog.search(string, 0, 0) }
      assert_equal 2, prog.interrupt_calls, engine
    end
  end

  # A matching that stops says that it did not match, and sets no match, even
  # where its engine found one before it stopped: after the match of `a`,
  # the Pike VM and the DFA go on for one of `[a-z]*\d`, which comes first.
  def test_no_match_at_a_stop
    string = "a#{'b' * (1 << 20)}"
    %i[backtrack pike dfa].each do |engine|
      prog = program('\A(?:[a-z]*\d|a)', engine)
      %i[search match_at].each do |method|
        prog.clock_step = CLOCK_STEP
        prog.interrupt_after = nil
        prog.match_limits = { match_timeout_ns: 1 }
        assert_stops(TIMEOUT, engine, method) { prog.public_send(method, string, 0, 0) }
        refute_predicate prog, :last_matched?, "#{engine} #{method} at a timeout"
        refute_predicate prog, :last_match_set?, "#{engine} #{method} at a timeout"
        prog.clock_step = nil
        prog.interrupt_after = 1
        assert_stops(INTERRUPTED, engine, method) { prog.public_send(method, string, 0, 0) }
        refute_predicate prog, :last_matched?, "#{engine} #{method} at an interrupt"
        refute_predicate prog, :last_match_set?, "#{engine} #{method} at an interrupt"
        prog.interrupt_after = nil
        prog.match_limits = nil
        assert_equal [0, 1], range(prog.public_send(method, string, 0, 0)), "#{engine} #{method}"
        assert_predicate prog, :last_matched?, "#{engine} #{method}"
        assert_predicate prog, :last_match_set?, "#{engine} #{method}"
      end
    end
  end

  # A matching that ends before its first check point reads no clock and
  # calls no interrupt check.
  def test_quick_matching
    %i[backtrack pike dfa].each do |engine|
      prog = program('a[bc]d|needle', engine)
      prog.clock_step = CLOCK_STEP
      prog.interrupt_after = 0
      prog.match_limits = { match_timeout_ns: 1 }
      assert_equal [3, 6], range(prog.search('xx acd needle', 0, 0)), engine
      assert_equal [3, 6], range(prog.match_at('xx acd needle', 3, 3)), engine
      assert_equal 0, prog.clock_calls, engine
      assert_equal 0, prog.interrupt_calls, engine
    end
  end

  # No timeout without a clock, or with a timeout of 0, when the clock is
  # not read.
  def test_no_timeout
    LONG_MATCHINGS.each do |engine, source, string|
      prog = program(source, engine)
      prog.clock_step = nil
      prog.match_limits = { match_timeout_ns: 1 }
      assert_nil prog.match_at(string, 0, 0), "#{engine} #{source} without a clock"
      prog.clock_step = CLOCK_STEP
      prog.match_limits = { match_timeout_ns: 0 }
      assert_nil prog.match_at(string, 0, 0), "#{engine} #{source} with a timeout of 0"
      assert_equal 0, prog.clock_calls, "#{engine} #{source}"
    end
  end

  # The limits of the matchings given to the compiler are kept by the
  # program (by default, with the timeout of the tests, 10 seconds by the
  # fake clock); those of the state replace them, until they are taken away.
  def test_limits_of_the_program_and_of_the_state
    defaults = compile('\A[a-z]*\d').match_limits
    assert_equal 10_000_000_000, defaults[:match_timeout_ns]
    prog = compile('\A[a-z]*\d', match_limits: { match_timeout_ns: 1, max_memo_table_size: 1 << 20 })
    assert_equal defaults.merge(match_timeout_ns: 1, max_memo_table_size: 1 << 20), prog.match_limits
    string = 'a' * 100_000
    prog.engine = :backtrack
    prog.clock_step = CLOCK_STEP
    assert_stops(TIMEOUT, :backtrack, 'the limits of the program') { prog.match_at(string, 0, 0) }
    prog.match_limits = { match_timeout_ns: 0 }
    assert_nil prog.match_at(string, 0, 0), 'the limits of the state'
    prog.match_limits = nil
    assert_stops(TIMEOUT, :backtrack, 'the limits of the program again') { prog.match_at(string, 0, 0) }
    assert_raises(ArgumentError) { prog.match_limits = { timeout: 1 } }
  end

  # After a matching that stopped, the state matches again, with the memo
  # table, and a search again is a search.
  def test_state_after_a_stop
    string = "#{'a' * 100_000}c"
    %i[always never].each do |memo_mode|
      prog = program('\A(?:ab|a)*c', :backtrack)
      prog.memo_mode = memo_mode
      prog.clock_step = CLOCK_STEP
      prog.match_limits = { match_timeout_ns: 1 }
      assert_stops(TIMEOUT, :backtrack, memo_mode) { prog.search(string, 0, 0) }
      prog.clock_step = nil
      assert_equal [0, string.bytesize], range(prog.search_again(string, 0, 0)), memo_mode
      assert_equal [0, string.bytesize], range(prog.search(string, 0, 0)), memo_mode
    end
  end

  def test_error_codes
    assert_equal TIMEOUT, Naraku.error_message(Naraku::ErrorCode::MATCH_TIMEOUT)
    assert_equal INTERRUPTED, Naraku.error_message(Naraku::ErrorCode::MATCH_INTERRUPTED)
  end

  private

  # The range of the match of a result of a program, or nil.
  def range(result) = result&.first&.first(2)

  def compile(source, **)
    parser = Naraku::Parser.new(ENC, source.b)
    compile_tree(parser, parser.parse, ENC, **)
  end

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
