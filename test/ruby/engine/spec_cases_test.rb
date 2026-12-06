# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../spec_cases'

# Runs the test cases of the specification on the matching of Naraku (the
# compiler and the engine it chooses), again by the virtual machine, by it
# with the memo table from the beginning of each search, by it with the
# programs compiled without the optimizations, and again by the NFA (the
# Pike VM) and by the DFA of the program if it has them. A construction that
# the compiler does not have yet skips the case.
module EngineSpecCasesTest
  include NarakuImplementations

  Inputs = SpecCases::Inputs

  # What `search_by` returns for a program without the automaton to run by.
  NO_AUTOMATON = Object.new.freeze

  SpecCases.all.each do |spec_case|
    define_method("test_#{spec_case.name}") do
      spec_case.asserts.each { check(it, :auto) }
    end
    define_method("test_#{spec_case.name}_by_backtrack") do
      spec_case.asserts.each { check(it, :auto, engine: :backtrack) }
    end
    define_method("test_#{spec_case.name}_with_memo") do
      spec_case.asserts.each { check(it, :always, engine: :backtrack) }
    end
    define_method("test_#{spec_case.name}_unoptimized") do
      spec_case.asserts.each { check(it, :auto, optimize: false, engine: :backtrack) }
    end
    define_method("test_#{spec_case.name}_by_pike") do
      checked = spec_case.asserts.map { check(it, :auto, engine: :pike) }
      skip 'no NFA' unless checked.any?
    end
    define_method("test_#{spec_case.name}_by_dfa") do
      checked = spec_case.asserts.map { check(it, :auto, engine: :dfa) }
      skip 'no DFA' unless checked.any?
    end
  end

  private

  # Checks the result of a test case: returns false if it is to be run by an
  # automaton of the program, which has none.
  def check(assert, memo_mode, optimize: true, engine: :auto)
    kind, expected = assert.result
    match = search_by(assert, memo_mode, optimize, engine)
    return false if match.equal?(NO_AUTOMATON)

    case kind
    when :error then flunk "#{assert.line}: expected the error #{expected}"
    when :no_match then assert_nil match, assert.line
    when :matches then assert_equal expected, match, assert.line
    else
      refute_nil match, assert.line
      assert_equal expected, match.to_a, assert.line
    end
    true
  rescue Naraku::ParseError, Naraku::IncompatibleEncoding => e
    raise unless kind == :error

    assert_equal expected, error_name(e), assert.line
    true
  rescue NotImplementedError => e
    skip "#{assert.line}: #{e.message}"
  end

  # The match of a search, or, for `MATCHES`, the successive matches (as
  # `[[b, e], ...]` each).
  def search_by(assert, memo_mode, optimize, engine)
    pattern = Inputs.pattern_of(assert) { |flag| skip "#{assert.line}: the flag #{flag}" }
    string, enc = Inputs.string_of(assert)
    regexp = new_regexp(pattern.bytes, pattern.encoding, fixed_encoding: pattern.fixed_encoding,
                                                         no_encoding: pattern.no_encoding, optimize:,
                                                         **pattern.options)
    regexp.memo_mode = memo_mode
    regexp.engine = engine
    return NO_AUTOMATON unless %i[auto backtrack].include?(engine) ||
                               regexp.program.public_send(engine == :pike ? :nfa? : :dfa?)

    return regexp.matches(string, enc, assert.pos).map(&:to_a) if assert.all

    regexp.search(string, enc, assert.pos)
  end

  def error_name(error)
    case error
    when Naraku::ParseError then Inputs::ERROR_NAMES.fetch(error.error_code)
    else Inputs::INCOMPATIBLE_ENCODING
    end
  end
end

NarakuImplementations.test_classes(EngineSpecCasesTest)
