# frozen_string_literal: true

require_relative 'test_helper'

class ErrorCodeTest < Minitest::Test
  def codes = Naraku::ErrorCode.constants.to_h { [it, Naraku::ErrorCode.const_get(it)] }

  def test_code_of_parse_error
    error = assert_raises(Naraku::ParseError) { Naraku::Parser.new(Naraku::Encoding::UTF_8, '(?<=a\K)').parse }
    assert_equal Naraku::ErrorCode::KEEP_IN_LOOKAROUND, error.error_code
  end

  def test_code_of_error_of_input
    assert_equal 'invalid byte sequence', Naraku.error_message(Naraku::ErrorCode::INVALID_BYTE_SEQUENCE)
    assert_equal 'invalid normalization form', Naraku.error_message(Naraku::ErrorCode::INVALID_NORMALIZATION_FORM)
  end

  # An error that a function of the C API returns keeps its code, as the C
  # caller gets it.
  def test_code_of_error_of_function
    error = assert_raises(Naraku::Error) { Naraku::Encoding.prop_name_lookup('Foo') }
    assert_equal Naraku::ErrorCode::INVALID_CHAR_PROP_NAME, error.error_code
    assert_equal :input, Naraku.error_category(error.error_code)
    assert_equal Naraku.error_message(error.error_code), error.message
  end

  def test_error_raised_without_code
    assert_nil Naraku::Error.new('an error').error_code
  end

  # The names are of all the errors, each with its own code and message.
  def test_codes_are_of_errors
    assert_equal codes.values.uniq, codes.values
    codes.each do |name, code|
      assert_operator code, :>, 0, name
      refute_equal 'BUG: unknown error', Naraku.error_message(code), name
    end
  end

  def warning_codes = Naraku::WarningCode.constants.to_h { [it, Naraku::WarningCode.const_get(it)] }

  def test_code_of_parser_warning
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '\\i]')
    parser.parse
    warnings = parser.warnings.map { it[:warning] }
    assert_equal [Naraku::WarningCode::UNKNOWN_ESCAPE, Naraku::WarningCode::LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS],
                 warnings
  end

  # The names are of all the warnings (numbered from 0), each with its own
  # code and message.
  def test_codes_are_of_warnings
    assert_equal (0...warning_codes.size).to_a, warning_codes.values.sort
    warning_codes.each do |name, code|
      refute_equal 'BUG: unknown warning', Naraku.warning_message(code), name
    end
    assert_equal 'BUG: unknown warning', Naraku.warning_message(warning_codes.size)
  end

  def test_category_of_codes
    assert_equal :success, Naraku.error_category(0)
    assert_equal :resource, Naraku.error_category(Naraku::ErrorCode::MEMORY_ALLOCATION_FAILED)
    assert_equal :internal, Naraku.error_category(Naraku::ErrorCode::PARSER_BUG)
    assert_equal :api_misuse, Naraku.error_category(Naraku::ErrorCode::INVALID_CASE_FOLD)
    assert_equal :pattern, Naraku.error_category(Naraku::ErrorCode::KEEP_IN_LOOKAROUND)
    assert_equal :limit, Naraku.error_category(Naraku::ErrorCode::MATCH_TIMEOUT)
    assert_equal :input, Naraku.error_category(Naraku::ErrorCode::INVALID_BYTE_SEQUENCE)
  end

  # The category is told by the range of the code, at both ends of each.
  def test_category_by_range_of_code
    {
      1 => :resource, 99 => :resource, 100 => :internal, 199 => :internal, 200 => :api_misuse, 299 => :api_misuse,
      300 => :pattern, 699 => :pattern, 700 => :limit, 799 => :limit, 800 => :input, 899 => :input
    }.each do |code, category|
      assert_equal category, Naraku.error_category(code), code
    end
  end
end
