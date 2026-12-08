# frozen_string_literal: true

require_relative 'test_helper'

class ErrorCodeTest < Minitest::Test
  def codes = Naraku::ErrorCode.constants.to_h { [it, Naraku::ErrorCode.const_get(it)] }

  def test_code_of_parse_error
    error = assert_raises(Naraku::ParseError) { Naraku.parse('(?<=a\K)', Naraku::Encoding::UTF_8) }
    assert_equal Naraku::ErrorCode::KEEP_IN_LOOKAROUND, error.code
    assert_equal :pattern, error.category
  end

  def test_regexp_keeps_diagnostics_up_to_a_parse_error
    source = '(*max_parse_depth=13)\i('
    enc = Naraku::Encoding::UTF_8
    parsed = assert_raises(Naraku::ParseError) { Naraku.parse(source, enc) }
    compiled = assert_raises(Naraku::ParseError) { Naraku::Regexp.new(source, enc) }
    refute_empty parsed.warnings
    assert_equal 13, parsed.limits.max_parse_depth
    %i[code offset length warnings execution_settings limits].each do |field|
      assert_equal parsed.public_send(field), compiled.public_send(field), field
    end
  end

  def test_code_of_error_of_input
    assert_equal 'invalid byte sequence', Naraku::Error.from_code(Naraku::ErrorCode::INVALID_BYTE_SEQUENCE).message
    assert_equal 'invalid normalization form', Naraku::Error.from_code(Naraku::ErrorCode::INVALID_NORMALIZATION_FORM).message
  end

  def test_code_of_error_of_function
    assert_same Naraku::C::Error, Naraku::Error
    error = assert_raises(Naraku::Error) { Naraku::Encoding.prop_name_lookup('Foo') }
    assert_instance_of Naraku::C::Error, error
    assert_equal Naraku::ErrorCode::INVALID_CHAR_PROP_NAME, error.code
    assert_equal :input, error.category
    assert_equal Naraku::C.error_message(error.code), error.message
  end

  def test_error_raised_without_code
    error = Naraku::Error.new('an error')
    assert_nil error.code
    assert_nil error.category
    assert_equal 'an error', error.message
  end

  def test_codes_are_of_errors
    assert_equal codes.values.uniq, codes.values
    codes.each do |name, code|
      assert_operator code, :>, 0, name
      error = Naraku::Error.from_code(code)
      assert_equal code, error.code, name
      refute_equal 'BUG: unknown error', error.message, name
    end
  end

  def warning_codes = Naraku::WarningCode.constants.to_h { [it, Naraku::WarningCode.const_get(it)] }

  def test_code_of_parser_warning
    warnings = Naraku.parse('\\i]', Naraku::Encoding::UTF_8).warnings
    assert_equal [Naraku::WarningCode::UNKNOWN_ESCAPE, Naraku::WarningCode::LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS],
                 warnings.map(&:code)
    assert_equal([[0, 2], [2, 1]], warnings.map { [it.offset, it.length] })
    assert_equal ['\\i]', '\\i]'], warnings.map(&:pattern)
    assert_equal [Naraku::Encoding::UTF_8] * 2, warnings.map(&:enc)
  end

  def test_message_of_parser_warning
    warnings = Naraku.parse('\\i]', Naraku::Encoding::UTF_8).warnings
    assert_equal ["unknown escape sequence (at span 0...2)\n  /\\i]/\n   ^~",
                  "literal `]` outside character class (at span 2...3)\n  /\\i]/\n     ^"], warnings.map(&:message)
    warning = Naraku::ParserWarning.new(code: Naraku::WarningCode::UNKNOWN_ESCAPE, offset: 1, length: 0, pattern: 'ab',
                                        enc: Naraku::Encoding::UTF_8)
    assert_equal "unknown escape sequence (at offset 1)\n  /ab/\n    ^", warning.message
    assert_equal ['unknown escape sequence (at span 3...5)'], Naraku.parse("\u3042\\i", Naraku::Encoding::UTF_8).warnings.map(&:message)
  end

  def test_warning_is_a_value
    warning = Naraku::ParserWarning.new(code: Naraku::WarningCode::UNKNOWN_ESCAPE, offset: 0, length: 2, pattern: '\\i',
                                        enc: Naraku::Encoding::UTF_8)
    assert_equal warning, Naraku.parse('\\i', Naraku::Encoding::UTF_8).warnings.first
    refute_kind_of Exception, warning
    assert_raises(ArgumentError) { Naraku::ParserWarning.new(code: 0, offset: 0) }
  end

  def test_codes_are_of_warnings
    assert_equal (0...warning_codes.size).to_a, warning_codes.values.sort
    warning_codes.each do |name, code|
      refute_equal 'BUG: unknown warning', Naraku::C.warning_message(code), name
    end
    assert_equal 'BUG: unknown warning', Naraku::C.warning_message(warning_codes.size)
  end

  def test_category_of_codes
    category = ->(code) { Naraku::Error.from_code(code).category }
    assert_equal :success, category.call(0)
    assert_equal :resource, category.call(Naraku::ErrorCode::MEMORY_ALLOCATION_FAILED)
    assert_equal :internal, category.call(Naraku::ErrorCode::PARSER_BUG)
    assert_equal :api_misuse, category.call(Naraku::ErrorCode::INVALID_CASE_FOLD)
    assert_equal :pattern, category.call(Naraku::ErrorCode::KEEP_IN_LOOKAROUND)
    assert_equal :limit, category.call(Naraku::ErrorCode::MATCH_TIMEOUT)
    assert_equal :input, category.call(Naraku::ErrorCode::INVALID_BYTE_SEQUENCE)
  end

  def test_category_by_range_of_code
    {
      1 => :resource, 99 => :resource, 100 => :internal, 199 => :internal, 200 => :api_misuse, 299 => :api_misuse,
      300 => :pattern, 699 => :pattern, 700 => :limit, 799 => :limit, 800 => :input, 899 => :input
    }.each do |code, category|
      assert_equal category, Naraku::Error.from_code(code).category, code
    end
  end
end
