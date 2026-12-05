#include <naraku/error.h>

#include <naraku/internal/error_messages.h>

#include <stddef.h>

// The case of a message in a `switch`.
#define MESSAGE_CASE(code, message) \
  case code:                        \
    return (const uint8_t*)(message);

const uint8_t* nk_error_message(nk_error_t err) {
  switch (err) {
    case NK_SUCCESS:
      return NULL;
    // The errors that the parsers return:
    INK_PARSER_ERROR_MESSAGES(MESSAGE_CASE)
    // Errors of the caller:
    case NK_ERR_INVALID_CASE_MAP_LOCALE:
      return (const uint8_t*)"invalid locale for this case mapping";
    case NK_ERR_INVALID_CASE_FOLD:
      return (const uint8_t*)"invalid mode or locale of case folding";
    case NK_ERR_INVALID_NORMALIZATION_FORM:
      return (const uint8_t*)"invalid normalization form";
    // Errors of the input:
    case NK_ERR_INVALID_BYTE_SEQUENCE:
      return (const uint8_t*)"invalid byte sequence";
    case NK_ERR_UNSUPPORTED_ENCODING:
      return (const uint8_t*)"the operation is not available for the encoding";
    case NK_ERR_INVALID_CHAR_PROP_NAME:
      return (const uint8_t*)"invalid character property name";
    case NK_ERR_UNSUPPORTED_CHAR_PROPERTY:
      return (const uint8_t*)"unsupported character property";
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
    case NK_WARN_REDUNDANT_NESTED_QUANTIFIER:
      return (const uint8_t*)"redundant nested repeat operator";
  }

  return (const uint8_t*)"BUG: unknown warning";
}
