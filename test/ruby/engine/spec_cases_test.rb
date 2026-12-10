# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../spec_cases'

module EngineSpecCasesTest
  include NarakuImplementations
  include NarakuRangeCheck

  Inputs = SpecCases::Inputs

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
    define_method("test_#{spec_case.name}_minimal") do
      spec_case.asserts.each { check(it, :auto, minimal: true) }
    end
    define_method("test_#{spec_case.name}_minimal_first_bytes") do
      spec_case.asserts.each { check(it, :auto, minimal: :first_bytes) }
    end
    define_method("test_#{spec_case.name}_minimal_unoptimized") do
      spec_case.asserts.each { check(it, :auto, optimize: false, minimal: true) }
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

  # False if the program has no automaton to run by. `minimal` is
  # `:first_bytes` for a minimal program with the first bytes.
  def check(assert, memo_mode, optimize: true, minimal: false, engine: :auto)
    kind, expected = assert.result
    regexp, string, enc = regexp_by(assert, memo_mode, optimize, minimal, engine)
    return false if regexp.equal?(NO_AUTOMATON)

    match = search_by(assert, regexp, string, enc)
    case kind
    when :error then flunk "#{assert.line}: expected the error #{expected}"
    when :no_match then assert_nil match, assert.line
    when :matches then assert_equal expected, match, assert.line
    else
      refute_nil match, assert.line
      assert_equal expected, match.to_a, assert.line
    end
    assert_equal kind != :no_match, regexp.match?(string, enc, assert.pos), "#{assert.line} by match?" unless assert.all
    true
  rescue Naraku::Error => e
    raise unless kind == :error

    assert_equal expected, error_name(e), assert.line
    true
  rescue NotImplementedError => e
    skip "#{assert.line}: #{e.message}"
  end

  def regexp_by(assert, memo_mode, optimize, minimal, engine)
    pattern = Inputs.pattern_of(assert) { |flag| skip "#{assert.line}: the flag #{flag}" }
    string, enc = Inputs.string_of(assert)
    regexp = new_regexp(pattern.bytes, pattern.encoding, fixed_encoding: pattern.fixed_encoding,
                                                         no_encoding: pattern.no_encoding, optimize:,
                                                         minimal: minimal != false,
                                                         minimal_first_bytes: minimal == :first_bytes,
                                                         **pattern.options)
    regexp.memo_mode = memo_mode
    regexp.engine = engine
    return NO_AUTOMATON unless %i[auto backtrack].include?(engine) ||
                               regexp.program_for(string, enc).public_send(engine == :pike ? :nfa? : :dfa?)

    [regexp, string, enc]
  end

  def search_by(assert, regexp, string, enc)
    if assert.all
      matches = regexp.matches(string, enc, assert.pos).map(&:to_a)
      matches.each { assert_ranges_ordered(it, assert.line) }
      return matches
    end

    match = regexp.search(string, enc, assert.pos)
    assert_ranges_ordered(match.to_a, assert.line) if match
    match
  end

  def error_name(error) = Inputs::ERROR_NAMES.fetch(error.code)
end

NarakuImplementations.test_classes(EngineSpecCasesTest)
