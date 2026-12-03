#include <naraku_error.h>

#include <stddef.h>

const uint8_t* nk_error_message(nk_error_t err) {
  switch (err) {
    // Normal cases:
    case NK_SUCCESS:
      return NULL;
    // General errors:
    case NK_ERR_MEMORY_ALLOCATION_FAILED:
      return (const uint8_t*)"memory allocation failed";
    case NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED:
      return (const uint8_t*)"memory limit exceeded";
    // Internal errors:
    case NK_ERR_INTERNAL_ERROR:
      return (const uint8_t*)"BUG: internal error";
    case NK_ERR_PARSER_BUG:
      return (const uint8_t*)"BUG: parser";
    // Parser-related errors:
    case NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN:
      return (const uint8_t*)"invalid byte sequence";
    case NK_ERR_INCOMPLETE_BYTE_SEQUENCE:
      return (const uint8_t*)"incomplete byte sequence";
    case NK_ERR_UNEXPECTED_END_OF_PATTERN:
      return (const uint8_t*)"unexpected end of pattern";
    case NK_ERR_INCOMPLETE_ESCAPE:
      return (const uint8_t*)"incomplete escape sequence";
    case NK_ERR_INVALID_ESCAPE:
      return (const uint8_t*)"invalid escape sequence";
    case NK_ERR_UNKNOWN_ESCAPE:
      return (const uint8_t*)"unknown escape sequence";
    case NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE:
      return (const uint8_t*)"invalid escaped byte sequence";
    case NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE:
      return (const uint8_t*)"incomplete escaped byte sequence";
    case NK_ERR_INCOMPLETE_HEX_ESCAPE:
      return (const uint8_t*)"incomplete \\x escape sequence";
    case NK_ERR_INCOMPLETE_META_ESCAPE:
      return (const uint8_t*)"incomplete \\M- escape sequence";
    case NK_ERR_INCOMPLETE_CONTROL_ESCAPE:
      return (const uint8_t*)"incomplete \\c/\\C- escape sequence";
    case NK_ERR_INVALID_META_ESCAPE_CODE:
      return (const uint8_t*)"invalid code in \\M- escape sequence";
    case NK_ERR_INVALID_CONTROL_ESCAPE_CODE:
      return (const uint8_t*)"invalid code in \\c/\\C- escape sequence";
    case NK_ERR_DUPLICATE_META_ESCAPE:
      return (const uint8_t*)"duplicate \\M- escape sequence";
    case NK_ERR_DUPLICATE_CONTROL_ESCAPE:
      return (const uint8_t*)"duplicate \\c/\\C- escape sequence";
    case NK_ERR_INCOMPLETE_UNICODE_ESCAPE:
      return (const uint8_t*)"incomplete Unicode escape sequence";
    case NK_ERR_EMPTY_UNICODE_ESCAPE_BRACE:
      return (const uint8_t*)"empty Unicode escape sequence brace";
    case NK_ERR_INVALID_UNICODE_ESCAPE:
      return (const uint8_t*)"invalid Unicode escape sequence";
    case NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE:
      return (const uint8_t*)"unclosed Unicode escape sequence brace";
    case NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING:
      return (const uint8_t*)"Unicode escape sequence in non-Unicode encoding";
    case NK_ERR_UNCLOSED_CHAR_PROP_ESCAPE_BRACE:
      return (const uint8_t*)"unclosed character property escape sequence brace";
    case NK_ERR_EMPTY_CHAR_PROP_NAME:
      return (const uint8_t*)"empty character property name";
    case NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER:
      return (const uint8_t*)"number in quantifier is too large";
    case NK_ERR_NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER:
      return (const uint8_t*)"numbers in quantifier are out of order";
    case NK_ERR_NOTHING_TO_REPEAT:
      return (const uint8_t*)"nothing to repeat";
    case NK_ERR_QUANTIFIED_ASSERTION:
      return (const uint8_t*)"target of repeat operator is invalid";
    case NK_ERR_UNMATCHED_CLOSE_PARENTHESIS:
      return (const uint8_t*)"unmatched close parenthesis";
    case NK_ERR_INCOMPLETE_GROUP_SPECIFIER:
      return (const uint8_t*)"incomplete group specifier";
    case NK_ERR_UNDEFINED_GROUP_OPTION:
      return (const uint8_t*)"undefined group option";
    case NK_ERR_UNTERMINATED_GROUP:
      return (const uint8_t*)"unterminated group: missing closing parenthesis";
    case NK_ERR_TOO_MANY_CAPTURE_GROUPS:
      return (const uint8_t*)"too many capture groups";
    case NK_ERR_INVALID_CONDITIONAL_GROUP:
      return (const uint8_t*)"invalid conditional group";
    case NK_ERR_INVALID_CONDITIONAL_CAPTURE_NUMBER:
      return (const uint8_t*)"invalid conditional capture number";
    case NK_ERR_PARSE_DEPTH_LIMIT_EXCEEDED:
      return (const uint8_t*)"parse depth limit exceeded";
    case NK_ERR_NON_BOOLEAN_GROUP_OPTION:
      return (const uint8_t*)"group option is not boolean";
    case NK_ERR_INVALID_GROUP_NAME:
      return (const uint8_t*)"invalid group name";
    case NK_ERR_EMPTY_GROUP_NAME:
      return (const uint8_t*)"empty group name";
    case NK_ERR_TOO_LARGE_CAPTURE_NUMBER:
      return (const uint8_t*)"capture number is too large";
    case NK_ERR_CAPTURE_NUMBER_OUT_OF_RANGE:
      return (const uint8_t*)"capture number is out of range";
    case NK_ERR_TOO_LARGE_CAPTURE_DEPTH:
      return (const uint8_t*)"capture depth is too large";
    case NK_ERR_INCOMPLETE_SUBEXP_CALL:
      return (const uint8_t*)"incomplete sub-expression call";
    case NK_ERR_INVALID_SUBEXP_CALL:
      return (const uint8_t*)"invalid sub-expression call";
    case NK_ERR_UNDEFINED_SUBEXP_CALL:
      return (const uint8_t*)"undefined sub-expression call";
    case NK_ERR_INCOMPLETE_BACK_REF:
      return (const uint8_t*)"incomplete back reference";
    case NK_ERR_INVALID_BACK_REF:
      return (const uint8_t*)"invalid back reference";
    case NK_ERR_UNDEFINED_BACK_REF:
      return (const uint8_t*)"undefined back reference";
    case NK_ERR_UNDEFINED_CONDITIONAL_REF:
      return (const uint8_t*)"undefined conditional reference";
    case NK_ERR_KEEP_IN_LOOKBEHIND:
      return (const uint8_t*)"invalid pattern in look-behind";
    case NK_ERR_UNTERMINATED_CHAR_CLASS:
      return (const uint8_t*)"unterminated character class";
    case NK_ERR_INVALID_CHAR_CLASS_RANGE:
      return (const uint8_t*)"invalid character class range";
    case NK_ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER:
      return (const uint8_t*)"character class range out of order";
    case NK_ERR_EMPTY_CHAR_CLASS:
      return (const uint8_t*)"empty character class";
    case NK_ERR_COMPLEMENT_OF_STRINGS:
      return (const uint8_t*)"negated character class may contain strings";
    case NK_ERR_CLASS_SETS_REQUIRED:
      return (const uint8_t*)"strings without (*class_sets)";
    case NK_ERR_MIXED_CHAR_CLASS_OPERATORS:
      return (const uint8_t*)"mixed operators in character class";
    case NK_ERR_EMPTY_CHAR_CLASS_OPERAND:
      return (const uint8_t*)"empty operand in character class";
    case NK_ERR_EMPTY_POSIX_CHAR_CLASS_NAME:
      return (const uint8_t*)"empty POSIX character class name";
    case NK_ERR_INVALID_POSIX_CHAR_CLASS_NAME:
      return (const uint8_t*)"invalid POSIX character class name";
    case NK_ERR_INCOMPLETE_SWITCH:
      return (const uint8_t*)"end pattern in switch";
    case NK_ERR_UNDEFINED_SWITCH:
      return (const uint8_t*)"undefined switch";
    case NK_ERR_INVALID_SWITCH_VALUE:
      return (const uint8_t*)"invalid switch value";
    case NK_ERR_MISPLACED_SWITCH:
      return (const uint8_t*)"switch not at the head of the pattern or a group";
    case NK_ERR_INCOMPLETE_CHAR_NAME:
      return (const uint8_t*)"unclosed character name escape sequence brace";
    case NK_ERR_EMPTY_CHAR_NAME:
      return (const uint8_t*)"empty character name";
    case NK_ERR_INVALID_CHAR_NAME_IN_PATTERN:
      return (const uint8_t*)"invalid character name";
    case NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN:
      return (const uint8_t*)"character name not in the encoding";
    case NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN:
      return (const uint8_t*)"unsupported character name";
    case NK_ERR_UNSUPPORTED_POSIX_BRACKET:
      return (const uint8_t*)"unsupported POSIX bracket expression";
    // Encoding-related errors:
    case NK_ERR_INVALID_CODE_POINT:
      return (const uint8_t*)"invalid code point";
    case NK_ERR_CODE_POINT_OUT_OF_RANGE:
      return (const uint8_t*)"code point is out of range";
    case NK_ERR_INVALID_CHAR_PROP_NAME:
    case NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN:
      return (const uint8_t*)"invalid character property name";
    case NK_ERR_UNSUPPORTED_CHAR_PROPERTY:
    case NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN:
      return (const uint8_t*)"unsupported character property";
    case NK_ERR_INVALID_BYTE_SEQUENCE:
      return (const uint8_t*)"invalid byte sequence";
    case NK_ERR_UNSUPPORTED_ENCODING:
      return (const uint8_t*)"the operation is not available for the encoding";
    case NK_ERR_INVALID_CASEMAP_TAILORING:
      return (const uint8_t*)"invalid tailoring for this case mapping";
    case NK_ERR_INVALID_FOLD_FLAGS:
      return (const uint8_t*)"invalid case folding flags";
    case NK_ERR_PARSER_WITHOUT_CHARSET:
      return (const uint8_t*)"the parser has no charset";
    case NK_ERR_INVALID_NORMALIZATION_FORM:
      return (const uint8_t*)"invalid normalization form";
    case NK_ERR_INVALID_CHAR_NAME:
      return (const uint8_t*)"invalid character name";
    case NK_ERR_CHAR_NAME_NOT_IN_ENCODING:
      return (const uint8_t*)"the character of the name is not in the encoding";
  }

  return (const uint8_t*)"BUG: unknown error";
}

const uint8_t* nk_warning_message(nk_warning_t warning) {
  switch (warning) {
    case NK_WARN_UNKNOWN_ESCAPE:
      return (const uint8_t*)"unknown escape sequence";
    case NK_WARN_LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS:
      return (const uint8_t*)"literal `]` outside character class";
    case NK_WARN_LITERAL_HYPHEN_IN_CHAR_CLASS:
      return (const uint8_t*)"literal `-` in character class";
    case NK_WARN_LITERAL_RIGHT_BRACKET_IN_CHAR_CLASS:
      return (const uint8_t*)"literal `]` in character class";
    case NK_WARN_LITERAL_HYPHEN_AT_BEGINNING_OF_CHAR_CLASS:
      return (const uint8_t*)"literal `-` at beginning of character class";
    case NK_WARN_LITERAL_HYPHEN_AT_END_OF_CHAR_CLASS:
      return (const uint8_t*)"literal `-` at end of character class";
    case NK_WARN_REDUNDANT_GROUP_OPTION_MINUS:
      return (const uint8_t*)"redundant '-' in group options";
  }

  return (const uint8_t*)"BUG: unknown warning";
}
