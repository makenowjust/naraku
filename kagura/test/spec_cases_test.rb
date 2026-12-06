# frozen_string_literal: true

require_relative '../../test/ruby/test_helper'
require_relative 'spec_cases'
require 'kagura'

# Runs the test cases of the specification on the reference implementation.
class SpecCasesTest < Minitest::Test
  # The encodings by their names (as Ruby names them).
  ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }
                                        .grep(Naraku::Encoding).to_h { [it.name, it] }.freeze

  PLACEHOLDERS = { 'TAB' => "\t", 'LF' => "\n", 'VT' => "\v", 'FF' => "\f", 'CR' => "\r" }.freeze

  FLAG_OPTIONS = {
    'i' => { is_ignore_case: true },
    'm' => { dot_allows_newline: true },
    'x' => { is_extended_mode: true },
    'a' => { char_type_is_ascii_only: true, posix_char_class_is_ascii_only: true },
  }.freeze

  # The flags of the encodings, as in Ruby: `u`, `e` and `s` fix the encoding
  # of the pattern; `n` does not, and the encoding of a pattern that reads
  # characters out of ASCII is fixed to ASCII-8BIT by the pattern itself. `n`
  # makes a pattern of no encoding (`Regexp::NOENCODING`), which a Unicode
  # escape does not make one of UTF-8. Each is `[encoding, fixed, no encoding]`.
  ENCODING_FLAGS = {
    'u' => ['UTF-8', true, false],
    'e' => ['EUC-JP', true, false],
    's' => ['Windows-31J', true, false],
    'n' => ['ASCII-8BIT', false, true],
  }.freeze

  # The names of the error codes by the codes.
  ERROR_NAMES = Naraku::ErrorCode.constants.to_h { [Naraku::ErrorCode.const_get(it), it.to_s] }.freeze

  # A string that cannot be matched to the pattern in its encoding; Naraku
  # has no code for it.
  INCOMPATIBLE_ENCODING = 'INCOMPATIBLE_ENCODING'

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

  # The pattern of the script encoding, or of the encoding of its flag; the
  # string of the script encoding, or of `string_enc`. The match of a search,
  # or, for `MATCHES`, the successive matches (as `[[b, e], ...]` each).
  def search_by(assert)
    options = {}
    pattern_encoding = assert.encoding
    fixed_encoding = no_encoding = false
    assert.flags.each_char do |flag|
      if (encoding_flag = ENCODING_FLAGS[flag])
        pattern_encoding, fixed_encoding, no_encoding = encoding_flag
      else
        options.merge!(FLAG_OPTIONS.fetch(flag) { skip "#{assert.line}: the flag #{flag}" })
      end
    end

    pattern = encode_pattern(assert.pattern, assert.encoding, pattern_encoding)
    string = encode_string(assert.string, assert.encoding, assert.string_encoding)
    regexp = Kagura::Regexp.new(pattern, ENCODINGS.fetch(pattern_encoding), fixed_encoding:, no_encoding:, **options)
    enc = ENCODINGS.fetch(assert.string_encoding)
    return regexp.matches(string, enc, assert.pos).map(&:to_a) if assert.all

    regexp.search(string, enc, assert.pos)
  end

  def error_name(error)
    case error
    when Naraku::ParseError then ERROR_NAMES.fetch(error.error_code)
    when Kagura::InvalidByteSequence then ERROR_NAMES.fetch(Kagura::InvalidByteSequence::ERROR_CODE)
    else INCOMPATIBLE_ENCODING
    end
  end

  # The placeholders (`<TAB>`, `<xHH>`, ...) are replaced after the encoding:
  # `<xHH>` is the byte itself, and `<PARENS*N>` is `()` repeated `N` times.
  def encode_pattern(pattern, script, encoding)
    pattern.split(/(<(?:TAB|LF|VT|FF|CR|x\h\h|PARENS\*\d+)>)/).map do |part|
      if (m = part.match(/\A<x(\h\h)>\z/))
        m[1].to_i(16).chr.b
      elsif (m = part.match(/\A<PARENS\*(\d+)>\z/))
        transcode('()' * m[1].to_i, script, encoding)
      elsif (m = part.match(/\A<(\w+)>\z/)) && PLACEHOLDERS.key?(m[1])
        transcode(PLACEHOLDERS.fetch(m[1]), script, encoding)
      else
        transcode(part, script, encoding)
      end
    end.join.b
  end

  # The string is a Ruby string literal (with its escapes) in the script
  # encoding: an escape of a byte (`\xHH`) is the byte itself, and the other
  # characters are encoded.
  def encode_string(string, script, encoding)
    string.scan(/\\x\h{1,2}|\\[0-7]{1,3}|\\u\{[^}]*\}|\\u\h{4}|\\.|./m).map do |token|
      if token.start_with?('\x')
        token[2..].to_i(16).chr.b
      elsif token.match?(/\A\\[0-7]/)
        token[1..].to_i(8).chr.b
      elsif token.start_with?('\\')
        transcode("\"#{token}\"".undump, script, encoding)
      else
        transcode(token, script, encoding)
      end
    end.join.b
  end

  # A text of the script, in `encoding`: the bytes in the script encoding
  # for ASCII-8BIT (as a literal of Ruby with `n`).
  def transcode(text, script, encoding)
    encoding == 'ASCII-8BIT' ? text.encode(script).b : text.encode(encoding).b
  end
end
