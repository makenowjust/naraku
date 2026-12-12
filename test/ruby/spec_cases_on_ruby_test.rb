# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'spec_cases'

# The test cases of the spec on the Ruby that runs the tests.
#
# `(onigmo=...)` is the result of Onigmo (Ruby), so the result of the Ruby must be it. Without it, Onigmo has the same
# result as Naraku, so the result of the Ruby must be the result of the test case. The results of the errors are the
# messages of Ruby, which start with the one that the test case has.
class SpecCasesOnRubyTest < Minitest::Test
  Inputs = SpecCases::Inputs

  Regexp.timeout = 3

  IGNORED_OPTIONS = %i[ignore_case dot_allows_newline extended_mode].freeze

  SpecCases.all.each do |spec_case|
    define_method("test_#{spec_case.name}_on_ruby") do
      spec_case.asserts.each { check(it) unless it.all }
    end
  end

  private

  def check(assert)
    pattern = Inputs.pattern_of(assert) { skip "#{assert.line}: the flag #{it}" }
    expected = assert.onigmo ? onigmo_result(assert.onigmo) : assert.result
    actual = silently { ruby_result(assert, pattern) }
    assert_equal expected.first, actual.first, assert.line
    case actual.first
    when :match then assert_equal expected.last, actual.last, assert.line
    when :error then assert_match(/\A[A-Z_0-9]+\z/, expected.last) unless assert.onigmo
    end
    return unless assert.onigmo && actual.first == :error

    # The spec writes a tab in a message as `\t`.
    assert actual.last.gsub("\t", '\t').start_with?(expected.last), "#{assert.line}: #{actual.last}"
  end

  def silently
    verbose = $VERBOSE
    $VERBOSE = nil
    yield
  ensure
    $VERBOSE = verbose
  end

  def onigmo_result(text)
    case text
    when /\AMATCH `\[(.*)\]`\z/ then [:match, SpecCases.parse_ranges(Regexp.last_match(1))]
    when 'NO MATCH' then [:no_match]
    when /\AERROR `"(.*)"`\z/ then [:error, Regexp.last_match(1)]
    else raise "cannot read the result of Onigmo: #{text}"
    end
  end

  def ruby_result(assert, pattern)
    string, string_encoding = Inputs.string_of(assert)
    string = string.dup.force_encoding(Encoding.find(string_encoding.name))
    regexp = Regexp.new(pattern.bytes.force_encoding(Encoding.find(pattern.encoding.name)), options_of(pattern))
    match = regexp.match(string, string.byteslice(0, assert.pos).force_encoding(string.encoding).length)
    return [:no_match] unless match

    [:match, Array.new(match.size) { |i| (begin_, end_ = match.byteoffset(i)) && begin_ && [begin_, end_] }]
  rescue Regexp::TimeoutError
    [:error, 'regexp match timeout']
  rescue RegexpError, ArgumentError, EncodingError => e
    [:error, e.message]
  end

  def options_of(pattern)
    skip 'an option of the pattern' unless (pattern.options.keys - IGNORED_OPTIONS).empty?

    options = 0
    options |= Regexp::IGNORECASE if pattern.options[:ignore_case]
    options |= Regexp::MULTILINE if pattern.options[:dot_allows_newline]
    options |= Regexp::EXTENDED if pattern.options[:extended_mode]
    options |= Regexp::FIXEDENCODING if pattern.fixed_encoding
    options |= Regexp::NOENCODING if pattern.no_encoding
    options
  end
end
