# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require_relative '../../test/ruby/spec_cases'
require 'kagura'

# Runs the test cases of the specification on the reference implementation.
class SpecCasesTest < Minitest::Test
  Inputs = SpecCases::Inputs

  SpecCases.all.each do |spec_case|
    define_method("test_#{spec_case.name}") do
      spec_case.asserts.each { check(it) }
    end
  end

  private

  def check(assert)
    kind, expected = assert.result
    match = search_by(assert)
    case kind
    when :error then flunk "#{assert.line}: expected the error #{expected}"
    when :no_match then assert_nil match, assert.line
    when :matches then assert_equal expected, match, assert.line
    else
      refute_nil match, assert.line
      assert_equal expected, match.to_a, assert.line
    end
  rescue Naraku::ParseError, Kagura::InvalidByteSequence, Kagura::IncompatibleEncoding => e
    raise unless kind == :error

    assert_equal expected, error_name(e), assert.line
  rescue NotImplementedError => e
    skip "#{assert.line}: #{e.message}"
  end

  # The match of a search, or, for `MATCHES`, the successive matches (as
  # `[[b, e], ...]` each).
  def search_by(assert)
    pattern = Inputs.pattern_of(assert) { |flag| skip "#{assert.line}: the flag #{flag}" }
    string, enc = Inputs.string_of(assert)
    regexp = Kagura::Regexp.new(pattern.bytes, pattern.encoding, fixed_encoding: pattern.fixed_encoding,
                                                                 no_encoding: pattern.no_encoding, **pattern.options)
    return regexp.matches(string, enc, assert.pos).map(&:to_a) if assert.all

    regexp.search(string, enc, assert.pos)
  end

  def error_name(error)
    case error
    when Naraku::ParseError then Inputs::ERROR_NAMES.fetch(error.code)
    when Kagura::InvalidByteSequence then Inputs::ERROR_NAMES.fetch(Kagura::InvalidByteSequence::ERROR_CODE)
    else Inputs::INCOMPATIBLE_ENCODING
    end
  end
end
