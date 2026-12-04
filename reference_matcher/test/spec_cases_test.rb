# frozen_string_literal: true

require_relative '../../test/test_helper'
require_relative 'spec_cases'
require 'reference_matcher'

# Runs the test cases of the specification on the reference implementation.
class SpecCasesTest < Minitest::Test
  ENCODINGS = {
    'UTF-8' => Naraku::Encoding::UTF_8,
    'UTF-16LE' => Naraku::Encoding::UTF_16LE,
    'Windows-31J' => Naraku::Encoding::WINDOWS_31J,
    'ASCII-8BIT' => Naraku::Encoding::ASCII_8BIT,
    'US-ASCII' => Naraku::Encoding::US_ASCII,
  }.freeze

  PLACEHOLDERS = { 'TAB' => "\t", 'LF' => "\n", 'VT' => "\v", 'FF' => "\f", 'CR' => "\r" }.freeze

  FLAG_OPTIONS = {
    'i' => { is_ignore_case: true },
    'm' => { dot_allows_newline: true },
    'x' => { is_extended_mode: true },
    'a' => { char_type_is_ascii_only: true, posix_char_class_is_ascii_only: true },
    'u' => { char_type_is_ascii_only: false, posix_char_class_is_ascii_only: false },
  }.freeze

  SpecCases.all.each do |spec_case|
    define_method("test_#{spec_case.name}") do
      spec_case.asserts.each { check(it) }
    end
  end

  private

  def check(assert)
    enc = ENCODINGS.fetch(assert.encoding)
    options = assert.flags.each_char.map { FLAG_OPTIONS.fetch(it) { skip "#{assert.line}: the flag #{it}" } }.reduce({}, :merge)
    pattern = encode_pattern(assert.pattern, assert.encoding)
    string = encode_string(assert.string, assert.encoding)

    kind, expected = assert.result
    if kind == :error
      assert_raises(Naraku::ParseError, assert.line) { ReferenceMatcher::Regexp.new(pattern, enc, **options) }
      return
    end

    match = ReferenceMatcher::Regexp.new(pattern, enc, **options).search(string, enc, assert.pos)
    if kind == :no_match
      assert_nil match, assert.line
    else
      refute_nil match, assert.line
      assert_equal expected, match.to_a, assert.line
    end
  rescue NotImplementedError => e
    skip "#{assert.line}: #{e.message}"
  end

  # The placeholders (`<TAB>`, `<xHH>`, ...) are replaced after the encoding:
  # `<xHH>` is the byte itself.
  def encode_pattern(pattern, encoding)
    pattern.split(/(<(?:TAB|LF|VT|FF|CR|x\h\h)>)/).map do |part|
      if (m = part.match(/\A<x(\h\h)>\z/))
        m[1].to_i(16).chr.b
      elsif (m = part.match(/\A<(\w+)>\z/)) && PLACEHOLDERS.key?(m[1])
        PLACEHOLDERS.fetch(m[1]).encode(encoding).b
      else
        part.encode(encoding).b
      end
    end.join.b
  end

  # The string is a Ruby string literal (with its escapes) in the script
  # encoding: an escape of a byte (`\xHH`) is the byte itself, and the other
  # characters are encoded.
  def encode_string(string, encoding)
    string.scan(/\\x\h{1,2}|\\u\{[^}]*\}|\\u\h{4}|\\.|./m).map do |token|
      if token.start_with?('\x')
        token[2..].to_i(16).chr.b
      elsif token.start_with?('\\')
        "\"#{token}\"".undump.encode(encoding).b
      else
        token.encode(encoding).b
      end
    end.join.b
  end
end
