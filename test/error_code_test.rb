# frozen_string_literal: true

require_relative 'test_helper'

class ErrorCodeTest < Minitest::Test
  def codes = Naraku::ErrorCode.constants.to_h { [it, Naraku::ErrorCode.const_get(it)] }

  def test_code_of_parse_error
    error = assert_raises(Naraku::ParseError) { Naraku::Parser.new(Naraku::Encoding::UTF_8, '(?<=a\K)').parse }
    assert_equal Naraku::ErrorCode::KEEP_IN_LOOKBEHIND, error.error_code
  end

  def test_code_of_error_of_input
    assert_equal 'invalid byte sequence', Naraku.error_message(Naraku::ErrorCode::INVALID_BYTE_SEQUENCE)
    assert_equal 'invalid normalization form', Naraku.error_message(Naraku::ErrorCode::INVALID_NORMALIZATION_FORM)
  end

  # The names are of all the errors, each with its own code and message.
  def test_codes_are_of_errors
    assert_equal codes.values.uniq, codes.values
    codes.each do |name, code|
      assert_operator code, :>, 0, name
      refute_equal 'BUG: unknown error', Naraku.error_message(code), name
    end
  end
end
