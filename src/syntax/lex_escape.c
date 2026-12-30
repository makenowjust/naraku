#include <naraku/internal/syntax/lex_tokens.h>

static inline bool is_hexdecimal_digit(uint32_t code) {
  return ('0' <= code && code <= '9') || ('A' <= code && code <= 'F') || ('a' <= code && code <= 'f');
}

static inline bool is_octal_digit(uint32_t code) {
  return '0' <= code && code <= '7';
}

static inline bool is_ascii_printable(uint32_t code) {
  return ('\t' <= code && code <= '\r') || (' ' <= code && code <= '~');
}

static inline void consume_contiguous_hex_digits(ink_parser_t* parser) {
  while (!is_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS || !is_hexdecimal_digit(code)) {
      return;
    }
    parser->pattern_bytes_cursor += width;
  }
}

static nk_error_t lex_hexdecimal_number(
  ink_parser_t* parser,
  uint32_t* out_code,
  int min_digits,
  int max_digits,
  nk_error_t incomplete_error
) {
  *out_code = 0;
  int digits = 0;

  while (!is_at_end(parser) && digits < max_digits) {
    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    uint32_t digit_value;
    if (is_decimal_digit(code)) {
      digit_value = code - '0';
    } else if (is_hexdecimal_digit(code)) {
      digit_value = (code & 0x0F) + 9;
    } else {
      break;
    }

    *out_code = (*out_code << 4) | digit_value;
    parser->pattern_bytes_cursor += width;
    digits++;
  }

  if (digits < min_digits) {
    return incomplete_error;
  }

  return NK_SUCCESS;
}

static inline void skip_whitespace_in_unicode_brace(ink_parser_t* parser) {
  while (!is_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return;
    }

    bool is_space = (code == ' ' || ('\t' <= code && code <= '\r')) && code != '\n';
    if (!is_space) {
      break;
    }

    parser->pattern_bytes_cursor += width;
  }
}

static void set_error_span_to_next_char(ink_parser_t* parser) {
  int8_t width;
  uint32_t code;
  if (peek(parser, &width, &code) == NK_SUCCESS) {
    set_error_span(parser, parser->pattern_bytes_cursor, (size_t)width);
  } else {
    set_error_span(
      parser,
      parser->pattern_bytes_cursor,
      ink_bytes_len(parser->pattern_bytes_cursor, parser->pattern_bytes_end)
    );
  }
}

/**
 * Every value of 32 bits can be the code of `\x{...}`, so no value marks a
 * code given up.
 */
static inline void give_up_code(ink_parser_t* parser, uint32_t* out_code) {
  *out_code = 0;
  parser->has_given_up_code = true;
}

static inline bool take_given_up_code(ink_parser_t* parser) {
  bool has_given_up_code = parser->has_given_up_code;
  parser->has_given_up_code = false;
  return has_given_up_code;
}

#define UNICODE_ESCAPE_MAX_DIGITS 6
#define HEX_ESCAPE_MAX_DIGITS 8

/**
 * Not in the braces of `\u{...}` or `\x{...}`, which are left by their reader.
 */
static nk_error_t recover_from_escape_error(ink_parser_t* parser, nk_error_t err, uint32_t* out_code) {
  if (!parser->recovers_errors || parser->code_escape_brace_bytes != NULL) {
    return err;
  }
  switch (err) {
    case NK_ERR_INCOMPLETE_ESCAPE:
    case NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE:
    case NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE:
    case NK_ERR_INCOMPLETE_HEX_ESCAPE:
    case NK_ERR_INCOMPLETE_META_ESCAPE:
    case NK_ERR_INCOMPLETE_CONTROL_ESCAPE:
    case NK_ERR_INVALID_META_ESCAPE_CODE:
    case NK_ERR_INVALID_CONTROL_ESCAPE_CODE:
    case NK_ERR_DUPLICATE_META_ESCAPE:
    case NK_ERR_DUPLICATE_CONTROL_ESCAPE:
    case NK_ERR_TOO_LARGE_OCTAL_ESCAPE:
    case NK_ERR_INCOMPLETE_UNICODE_ESCAPE:
      break;
    default:
      return err;
  }
  const uint8_t* error_end = ink_bytes_end(parser->error_bytes, parser->error_bytes_len);
  err = recover_from_error(parser, err);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (error_end != NULL && error_end > parser->pattern_bytes_cursor) {
    parser->pattern_bytes_cursor = error_end;
  }
  give_up_code(parser, out_code);
  return NK_SUCCESS;
}

static nk_error_t skip_code_escape_brace(ink_parser_t* parser, bool* out_is_skipped) {
  *out_is_skipped = false;
  const uint8_t* cursor = parser->pattern_bytes_cursor;
  while (cursor < parser->pattern_bytes_end) {
    nk_char_t r = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
    if (r.status != NK_CHAR_VALID || r.code == ')') {
      return NK_SUCCESS;
    }
    cursor += r.len;
    if (r.code == '}') {
      parser->pattern_bytes_cursor = cursor;
      parser->code_escape_brace_bytes = NULL;
      parser->code_escape_brace_bytes_len = 0;
      *out_is_skipped = true;
      return NK_SUCCESS;
    }
  }
  return NK_SUCCESS;
}

static nk_error_t recover_from_code_escape_brace_error(
  ink_parser_t* parser,
  nk_error_t err,
  uint32_t* out_code,
  bool* out_is_unclosed_brace
) {
  if (!parser->recovers_errors) {
    return err;
  }
  const uint8_t* pattern_bytes = parser->pattern_bytes_cursor;
  const uint8_t* brace_bytes = parser->code_escape_brace_bytes;
  size_t brace_bytes_len = parser->code_escape_brace_bytes_len;
  bool is_skipped;
  nk_error_t skip_err = skip_code_escape_brace(parser, &is_skipped);
  if (skip_err != NK_SUCCESS || !is_skipped) {
    parser->pattern_bytes_cursor = pattern_bytes;
    parser->code_escape_brace_bytes = brace_bytes;
    parser->code_escape_brace_bytes_len = brace_bytes_len;
    return err;
  }
  err = recover_from_error(parser, err);
  if (err != NK_SUCCESS) {
    return err;
  }
  give_up_code(parser, out_code);
  *out_is_unclosed_brace = false;
  return NK_SUCCESS;
}

static nk_error_t unterminated_code_escape(ink_parser_t* parser) {
  set_error_span(parser, parser->code_escape_brace_bytes, parser->code_escape_brace_bytes_len);
  return NK_ERR_UNTERMINATED_CODE_ESCAPE;
}

/**
 * An encoding without the codes of Unicode takes only the ones up to 0x7F.
 */
static nk_error_t
check_unicode_escape_code(ink_parser_t* parser, uint32_t* out_code, const uint8_t* code_bytes, size_t code_bytes_len) {
  if ((nk_scheme_info(parser->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0 || *out_code <= 0x7F) {
    return NK_SUCCESS;
  }
  set_error_span(parser, code_bytes, code_bytes_len);
  nk_error_t err = recover_from_error(parser, NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING);
  if (err != NK_SUCCESS) {
    return err;
  }
  give_up_code(parser, out_code);
  return NK_SUCCESS;
}

/**
 * The codes are separated by spaces; after the last one, `}` is consumed and
 * the opening is cleared.
 */
static nk_error_t lex_code_escape_in_brace(
  ink_parser_t* parser,
  uint32_t* out_code,
  bool* out_is_unclosed_brace,
  const uint8_t** out_code_bytes,
  size_t* out_code_bytes_len
) {
  *out_code = 0;
  *out_is_unclosed_brace = true;
  *out_code_bytes = NULL;
  *out_code_bytes_len = 0;

  skip_whitespace_in_unicode_brace(parser);
  if (is_at_end(parser)) {
    return unterminated_code_escape(parser);
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (code == '}') {
    // Only before the first code.
    set_error_span(
      parser,
      parser->code_escape_brace_bytes,
      ink_bytes_len(parser->code_escape_brace_bytes, parser->pattern_bytes_cursor + width)
    );
    return recover_from_code_escape_brace_error(
      parser,
      NK_ERR_EMPTY_CODE_ESCAPE_BRACE,
      out_code,
      out_is_unclosed_brace
    );
  }

  const uint8_t* code_begin = parser->pattern_bytes_cursor;
  err = lex_hexdecimal_number(parser, out_code, 1, parser->code_escape_max_digits, NK_ERR_INVALID_CODE_ESCAPE);
  if (err != NK_SUCCESS) {
    if (err == NK_ERR_INVALID_CODE_ESCAPE) {
      set_error_span_to_next_char(parser);
      return recover_from_code_escape_brace_error(parser, err, out_code, out_is_unclosed_brace);
    }
    return err;
  }

  if (is_at_end(parser)) {
    return unterminated_code_escape(parser);
  }

  err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (is_hexdecimal_digit(code)) {
    consume_contiguous_hex_digits(parser);
    set_error_span_to_current(parser, code_begin);
    err = recover_from_error(parser, NK_ERR_CODE_POINT_OUT_OF_RANGE);
    if (err != NK_SUCCESS) {
      return err;
    }
    give_up_code(parser, out_code);
  }
  *out_code_bytes = code_begin;
  *out_code_bytes_len = ink_bytes_len(code_begin, parser->pattern_bytes_cursor);
  if (parser->code_escape_is_unicode) {
    err = check_unicode_escape_code(parser, out_code, code_begin, *out_code_bytes_len);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  skip_whitespace_in_unicode_brace(parser);
  if (is_at_end(parser)) {
    return unterminated_code_escape(parser);
  }

  err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (code == '}') {
    parser->pattern_bytes_cursor += width;
    *out_is_unclosed_brace = false;
    parser->code_escape_brace_bytes = NULL;
    parser->code_escape_brace_bytes_len = 0;
  }

  return NK_SUCCESS;
}

static nk_error_t lex_code_escape_brace(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  int max_digits,
  bool is_unicode,
  uint32_t* out_code,
  bool* out_is_unclosed_brace,
  const uint8_t** out_code_bytes,
  size_t* out_code_bytes_len
) {
  parser->code_escape_brace_bytes = escape_bytes;
  parser->code_escape_brace_bytes_len = ink_bytes_len(escape_bytes, parser->pattern_bytes_cursor);
  parser->code_escape_max_digits = max_digits;
  parser->code_escape_is_unicode = is_unicode;
  return lex_code_escape_in_brace(parser, out_code, out_is_unclosed_brace, out_code_bytes, out_code_bytes_len);
}

static nk_error_t lex_unicode_escape_impl(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  uint32_t* out_code,
  bool* out_is_unclosed_brace,
  const uint8_t** out_code_bytes,
  size_t* out_code_bytes_len
);

static nk_error_t lex_unicode_escape(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  uint32_t* out_code,
  bool* out_is_unclosed_brace,
  const uint8_t** out_code_bytes,
  size_t* out_code_bytes_len
) {
  nk_error_t err =
    lex_unicode_escape_impl(parser, escape_bytes, out_code, out_is_unclosed_brace, out_code_bytes, out_code_bytes_len);
  return recover_from_escape_error(parser, err, out_code);
}

static nk_error_t lex_unicode_escape_impl(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  uint32_t* out_code,
  bool* out_is_unclosed_brace,
  const uint8_t** out_code_bytes,
  size_t* out_code_bytes_len
) {
  *out_code = 0;
  *out_is_unclosed_brace = false;
  *out_code_bytes = NULL;
  *out_code_bytes_len = 0;

  if (is_at_end(parser)) {
    set_error_span_to_current(parser, escape_bytes);
    return NK_ERR_INCOMPLETE_UNICODE_ESCAPE;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (is_hexdecimal_digit(code)) {
    const uint8_t* codepoint_begin = parser->pattern_bytes_cursor;
    nk_error_t err = lex_hexdecimal_number(parser, out_code, 4, 4, NK_ERR_INCOMPLETE_UNICODE_ESCAPE);
    if (err != NK_SUCCESS) {
      if (err == NK_ERR_INCOMPLETE_UNICODE_ESCAPE) {
        set_error_span_to_current(parser, escape_bytes);
      }
      return err;
    }

    *out_code_bytes = codepoint_begin;
    *out_code_bytes_len = ink_bytes_len(codepoint_begin, parser->pattern_bytes_cursor);
    return check_unicode_escape_code(parser, out_code, codepoint_begin, *out_code_bytes_len);
  } else if (code == '{') {
    parser->pattern_bytes_cursor += width;
    return lex_code_escape_brace(
      parser,
      escape_bytes,
      UNICODE_ESCAPE_MAX_DIGITS,
      true,
      out_code,
      out_is_unclosed_brace,
      out_code_bytes,
      out_code_bytes_len
    );
  }

  set_error_span_to_current(parser, escape_bytes);
  return NK_ERR_INCOMPLETE_UNICODE_ESCAPE;
}

/**
 * Without `{`, nothing is consumed, also no line continuation: the caller may
 * put back the letter.
 */
static nk_error_t consume_escape_brace(ink_parser_t* parser, bool* out_has_brace) {
  *out_has_brace = false;
  const uint8_t* letter_end = parser->pattern_bytes_cursor;
  int8_t width;
  uint32_t code = 0;
  if (!is_at_end(parser)) {
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  if (code != '{') {
    parser->pattern_bytes_cursor = letter_end;
    return NK_SUCCESS;
  }
  parser->pattern_bytes_cursor += width;
  *out_has_brace = true;
  return NK_SUCCESS;
}

static nk_error_t
lex_octal_number(ink_parser_t* parser, uint32_t* out_code, int max_digits, nk_error_t incomplete_error) {
  *out_code = 0;
  int digits = 0;

  while (!is_at_end(parser) && digits < max_digits) {
    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (!is_octal_digit(code)) {
      break;
    }

    *out_code = (*out_code << 3) | (code - '0');
    parser->pattern_bytes_cursor += width;
    digits++;
  }

  if (digits == 0) {
    return incomplete_error;
  }

  return NK_SUCCESS;
}

/**
 * A larger number is not a back reference even when its group exists.
 */
#define BARE_BACK_REF_MAX_NUM 1000u

/**
 * `\1`..`\9`, and a larger number when there are as many groups before it. If
 * the digits are not one, nothing is consumed.
 */
static nk_error_t lex_bare_back_ref_num(ink_parser_t* parser, bool* out_is_back_ref, uint32_t* out_num) {
  *out_is_back_ref = false;
  const uint8_t* digits_bytes = parser->pattern_bytes_cursor;
  uint32_t num;
  nk_error_t err = ink_lex_decimal_number(parser, &num, BARE_BACK_REF_MAX_NUM, NK_ERR_INTERNAL_ERROR);
  if (err != NK_SUCCESS && err != NK_ERR_INTERNAL_ERROR) {
    return err;
  }
  if (err == NK_SUCCESS && (num <= 9 || num <= parser->num_capture_groups)) {
    *out_is_back_ref = true;
    *out_num = num;
    return NK_SUCCESS;
  }
  parser->pattern_bytes_cursor = digits_bytes;
  return NK_SUCCESS;
}

/**
 * `\x{...}` and the back references are not escapes of bytes: the caller
 * tells them apart.
 */
static inline bool is_byte_escape_letter(uint32_t code) {
  return is_octal_digit(code) || code == 'x' || code == 'c' || code == 'C' || code == 'M';
}

static nk_error_t report_unknown_escape(ink_parser_t* parser, const uint8_t* escape_bytes) {
  if (parser->group.strict_escapes) {
    set_error_span_to_current(parser, escape_bytes);
    return recover_from_error(parser, NK_ERR_UNKNOWN_ESCAPE);
  }
  report_warning(
    parser,
    NK_WARN_UNKNOWN_ESCAPE,
    escape_bytes,
    ink_bytes_len(escape_bytes, parser->pattern_bytes_cursor)
  );
  return NK_SUCCESS;
}

/**
 * An escape of an ASCII character, as the `X` of `\cX`, `\C-X` and `\M-X` and
 * alone, is its byte.
 */
static nk_error_t lex_escape_single_byte(ink_parser_t* parser, const uint8_t* escape_bytes, uint8_t* out_byte) {
  bool retry = true;
  bool control_prefix = false;
  bool meta_prefix = false;
  // The error of a code that `\M-` or `\c` cannot take.
  nk_error_t invalid_code_error = NK_ERR_PARSER_BUG;

  while (retry) {
    retry = false;

    if (parser->pattern_bytes_cursor >= parser->pattern_bytes_end) {
      set_error_span_to_current(parser, escape_bytes);
      return NK_ERR_INCOMPLETE_ESCAPE;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = peek_raw(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    switch (code) {
      case '\\':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\\';
        break;
      case 'n':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\n';
        break;
      case 't':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\t';
        break;
      case 'r':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\r';
        break;
      case 'f':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\f';
        break;
      case 'v':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\v';
        break;
      case 'a':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\a';
        break;
      case 'e':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\x1B';
        break;
      case 'b':
        parser->pattern_bytes_cursor += width;
        *out_byte = '\b';
        break;
      case 's':
        parser->pattern_bytes_cursor += width;
        *out_byte = ' ';
        break;

      case 'x':
      {
        parser->pattern_bytes_cursor += width;

        if (control_prefix || meta_prefix) {
          const uint8_t* letter_end = parser->pattern_bytes_cursor;
          bool has_brace;
          err = consume_escape_brace(parser, &has_brace);
          if (err != NK_SUCCESS) {
            return err;
          }
          if (has_brace) {
            set_error_span(parser, escape_bytes, ink_bytes_len(escape_bytes, letter_end));
            return invalid_code_error;
          }
        }

        uint32_t hex_code;
        nk_error_t err = lex_hexdecimal_number(parser, &hex_code, 1, 2, NK_ERR_INCOMPLETE_HEX_ESCAPE);
        if (err != NK_SUCCESS) {
          if (err == NK_ERR_INCOMPLETE_HEX_ESCAPE) {
            set_error_span_to_current(parser, escape_bytes);
          }
          return err;
        }
        *out_byte = (uint8_t)hex_code;
        break;
      }

      case '0':
      case '1':
      case '2':
      case '3':
      case '4':
      case '5':
      case '6':
      case '7':
      {
        uint32_t octal_code;
        nk_error_t err = lex_octal_number(parser, &octal_code, 3, NK_ERR_PARSER_BUG);
        if (err != NK_SUCCESS) {
          return err;
        }
        if (octal_code > 0xFF) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_TOO_LARGE_OCTAL_ESCAPE;
        }
        *out_byte = (uint8_t)octal_code;
        break;
      }

      case 'M':
      {
        parser->pattern_bytes_cursor += width;
        if (meta_prefix) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_DUPLICATE_META_ESCAPE;
        }
        meta_prefix = true;
        if (is_at_end(parser)) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INCOMPLETE_META_ESCAPE;
        }

        int8_t width;
        uint32_t code;
        nk_error_t err = consume(parser, &width, &code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (code != '-' || is_at_end(parser)) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INCOMPLETE_META_ESCAPE;
        }

        err = consume(parser, &width, &code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (code == '\\') {
          retry = true;
          invalid_code_error = NK_ERR_INVALID_META_ESCAPE_CODE;
          continue;
        }
        if (!is_ascii_printable(code)) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INVALID_META_ESCAPE_CODE;
        }

        *out_byte = (uint8_t)code;
        break;
      }

      case 'c':
      case 'C':
      {
        bool needs_hyphen = code == 'C';
        parser->pattern_bytes_cursor += width;
        if (control_prefix) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_DUPLICATE_CONTROL_ESCAPE;
        }
        control_prefix = true;

        if (is_at_end(parser)) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INCOMPLETE_CONTROL_ESCAPE;
        }

        int8_t width;
        uint32_t code;
        nk_error_t err = consume(parser, &width, &code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (needs_hyphen) {
          if (code != '-' || is_at_end(parser)) {
            set_error_span_to_current(parser, escape_bytes);
            return NK_ERR_INCOMPLETE_CONTROL_ESCAPE;
          }

          err = consume(parser, &width, &code);
          if (err != NK_SUCCESS) {
            return err;
          }
        }

        if (code == '\\') {
          retry = true;
          invalid_code_error = NK_ERR_INVALID_CONTROL_ESCAPE_CODE;
          continue;
        }
        if (!is_ascii_printable(code)) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INVALID_CONTROL_ESCAPE_CODE;
        }
        if (code == '?') {
          control_prefix = false;
          code = 0x7F;
        }
        *out_byte = (uint8_t)code;
        break;
      }

      default:
        // `\u` and `\x{` stand for a character, not for a byte.
        if (!is_ascii_printable(code) || code == 'u') {
          set_error_span(parser, escape_bytes, ink_bytes_len(escape_bytes, parser->pattern_bytes_cursor + width));
          return invalid_code_error;
        }

        parser->pattern_bytes_cursor += width;
        if ((control_prefix || meta_prefix) && is_ascii_alnum(code)) {
          err = report_unknown_escape(parser, escape_bytes);
          if (err != NK_SUCCESS) {
            return err;
          }
        }
        *out_byte = (uint8_t)code;
        break;
    }
  }

  // As Ruby's literals: `\C-x` and `\cx` keep the bit 0x80 of `x`, and `\C-?`
  // is 0x7F.
  if (control_prefix) {
    *out_byte &= 0x9F;
  }
  if (meta_prefix) {
    *out_byte |= 0x80;
  }

  return NK_SUCCESS;
}

static nk_error_t
lex_char_escape_impl(ink_parser_t* parser, const uint8_t* escape_bytes, bool reads_back_refs, uint32_t* out_code);
static nk_error_t
lex_escape_bytes(ink_parser_t* parser, const uint8_t* escape_bytes, bool reads_back_refs, uint32_t* out_code);
static nk_error_t lex_continued_escape_bytes(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  bool reads_back_refs,
  uint8_t* bytes,
  size_t len,
  int count
);

/**
 * An escape of a byte begins a run of them, of which the first character is
 * read; another escape is its ASCII character, of the same code in every
 * encoding. `reads_back_refs` tells whether the digits after `\` may be a back
 * reference there, which ends a run.
 */
static nk_error_t
lex_char_escape(ink_parser_t* parser, const uint8_t* escape_bytes, bool reads_back_refs, uint32_t* out_code) {
  nk_error_t err = lex_char_escape_impl(parser, escape_bytes, reads_back_refs, out_code);
  return recover_from_escape_error(parser, err, out_code);
}

static nk_error_t
lex_char_escape_impl(ink_parser_t* parser, const uint8_t* escape_bytes, bool reads_back_refs, uint32_t* out_code) {
  int8_t width;
  uint32_t code;
  nk_error_t err = peek_raw(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (is_byte_escape_letter(code)) {
    return lex_escape_bytes(parser, escape_bytes, reads_back_refs, out_code);
  }

  uint8_t byte;
  err = lex_escape_single_byte(parser, escape_bytes, &byte);
  if (err != NK_SUCCESS) {
    return err;
  }
  *out_code = byte;
  return NK_SUCCESS;
}

static nk_error_t
lex_escape_bytes(ink_parser_t* parser, const uint8_t* escape_bytes, bool reads_back_refs, uint32_t* out_code) {
  uint8_t first_byte;
  nk_error_t err = lex_escape_single_byte(parser, escape_bytes, &first_byte);
  if (err != NK_SUCCESS) {
    return err;
  }

  uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
  bytes[0] = first_byte;
  size_t len = 1;

  // A scheme may tell only some of the missing bytes at a time: read them,
  // and ask again.
  nk_char_t r = nk_scheme_next(parser->scheme, bytes, len);
  while (r.status == NK_CHAR_INCOMPLETE) {
    if (r.missing == 0 || len + r.missing > NK_SCHEME_MAX_CHAR_LEN) {
      set_error_span_to_current(parser, escape_bytes);
      return NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE;
    }
    nk_error_t err = lex_continued_escape_bytes(parser, escape_bytes, reads_back_refs, bytes, len, r.missing);
    if (err != NK_SUCCESS) {
      return err;
    }
    len += r.missing;
    r = nk_scheme_next(parser->scheme, bytes, len);
  }

  if (r.status != NK_CHAR_VALID || r.len != len) {
    set_error_span_to_current(parser, escape_bytes);
    return NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE;
  }

  *out_code = r.code;
  return NK_SUCCESS;
}

/**
 * Nothing is consumed.
 */
static nk_error_t peek_byte_escape(ink_parser_t* parser, bool reads_back_refs, bool* out_is_byte_escape) {
  *out_is_byte_escape = false;
  const uint8_t* letter_bytes = parser->pattern_bytes_cursor;
  int8_t width;
  uint32_t code;
  nk_error_t err = peek_raw(parser, &width, &code);
  if (err != NK_SUCCESS || !is_byte_escape_letter(code)) {
    return err;
  }
  if (code == 'x') {
    parser->pattern_bytes_cursor += width;
    bool has_brace = false;
    err = consume_escape_brace(parser, &has_brace);
    parser->pattern_bytes_cursor = letter_bytes;
    if (err != NK_SUCCESS || has_brace) {
      return err;
    }
  }
  if (reads_back_refs && '1' <= code && code <= '7') {
    bool is_back_ref;
    uint32_t num;
    err = lex_bare_back_ref_num(parser, &is_back_ref, &num);
    parser->pattern_bytes_cursor = letter_bytes;
    if (err != NK_SUCCESS || is_back_ref) {
      return err;
    }
  }
  *out_is_byte_escape = true;
  return NK_SUCCESS;
}

/**
 * The run of escapes of bytes ends at anything else, also at another escape,
 * which is a character, and at a back reference.
 */
static nk_error_t lex_continued_escape_bytes(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  bool reads_back_refs,
  uint8_t* bytes,
  size_t len,
  int count
) {
  for (size_t i = len; i < len + (size_t)count; i++) {
    if (is_at_end(parser)) {
      set_error_span_to_current(parser, escape_bytes);
      return NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE;
    }

    int8_t backslash_width;
    uint32_t backslash_code;
    nk_error_t err = peek(parser, &backslash_width, &backslash_code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (backslash_code != '\\') {
      set_error_span_to_current(parser, escape_bytes);
      return NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE;
    }
    const uint8_t* continued_escape_bytes = parser->pattern_bytes_cursor;
    parser->pattern_bytes_cursor += backslash_width;

    // The escape after the run is left to be read again when the parser
    // recovers from the error.
    if (parser->pattern_bytes_cursor < parser->pattern_bytes_end) {
      bool is_byte_escape;
      err = peek_byte_escape(parser, reads_back_refs, &is_byte_escape);
      if (err != NK_SUCCESS) {
        return err;
      }
      if (!is_byte_escape) {
        parser->pattern_bytes_cursor = continued_escape_bytes;
        set_error_span(parser, escape_bytes, ink_bytes_len(escape_bytes, continued_escape_bytes));
        return NK_ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE;
      }
    }

    err = lex_escape_single_byte(parser, continued_escape_bytes, &bytes[i]);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

/**
 * `\` followed by a character that is not printable ASCII is the character
 * itself, as outside a name.
 */
static nk_error_t lex_escaped_char_in_name(ink_parser_t* parser, int8_t width, ink_pbuf_t* out_name_buf) {
  const uint8_t* char_bytes = parser->pattern_bytes_cursor;
  parser->pattern_bytes_cursor += width;
  if (out_name_buf == NULL) {
    return NK_SUCCESS;
  }
  ink_pbuf_t char_pbuf = {.type = INK_PBUF_VIEW, .bytes = char_bytes, .bytes_len = (size_t)width};
  return ink_pbuf_append(&parser->arena, out_name_buf, &char_pbuf);
}

static nk_error_t append_escaped_code_to_name(
  ink_parser_t* parser,
  ink_pbuf_t* out_name_buf,
  uint32_t code,
  const uint8_t* code_bytes,
  size_t code_bytes_len
) {
  if (take_given_up_code(parser)) {
    return NK_SUCCESS;
  }
  nk_error_t err = out_name_buf == NULL ? ink_encode_code_check(parser->scheme, code)
                                        : ink_pbuf_append_code(&parser->arena, out_name_buf, parser->scheme, code);
  if (err == NK_ERR_INVALID_CODE_POINT || err == NK_ERR_CODE_POINT_OUT_OF_RANGE) {
    set_error_span(parser, code_bytes, code_bytes_len);
    err = recover_from_error(parser, err);
  }
  return err;
}

/**
 * `*out_is_handled` is false for the escapes other than `\u...` and `\x{...}`.
 */
static nk_error_t lex_code_escape_in_name(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  int8_t width,
  uint32_t code,
  ink_pbuf_t* out_name_buf,
  bool* out_is_handled
) {
  *out_is_handled = false;
  if (code != 'u' && code != 'x') {
    return NK_SUCCESS;
  }
  const uint8_t* letter_bytes = parser->pattern_bytes_cursor;
  parser->pattern_bytes_cursor += width;

  uint32_t escaped_code;
  bool is_unclosed_brace;
  const uint8_t* code_bytes;
  size_t code_bytes_len;
  nk_error_t err;
  if (code == 'u') {
    err = lex_unicode_escape(parser, escape_bytes, &escaped_code, &is_unclosed_brace, &code_bytes, &code_bytes_len);
  } else {
    bool has_brace = false;
    err = consume_escape_brace(parser, &has_brace);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (!has_brace) {
      parser->pattern_bytes_cursor = letter_bytes;  // `\xHH`, a byte
      return NK_SUCCESS;
    }
    err = lex_code_escape_brace(
      parser,
      escape_bytes,
      HEX_ESCAPE_MAX_DIGITS,
      false,
      &escaped_code,
      &is_unclosed_brace,
      &code_bytes,
      &code_bytes_len
    );
  }
  if (err != NK_SUCCESS) {
    return err;
  }
  *out_is_handled = true;

  while (true) {
    err = append_escaped_code_to_name(parser, out_name_buf, escaped_code, code_bytes, code_bytes_len);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (!is_unclosed_brace) {
      return NK_SUCCESS;
    }
    err = lex_code_escape_in_brace(parser, &escaped_code, &is_unclosed_brace, &code_bytes, &code_bytes_len);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
}

/**
 * After the `\`, which something follows. `out_name_buf` may be NULL.
 */
nk_error_t ink_lex_escape_in_name(ink_parser_t* parser, const uint8_t* escape_bytes, ink_pbuf_t* out_name_buf) {
  int8_t width;
  uint32_t code;
  nk_error_t err = peek_raw(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (!is_ascii_printable(code)) {
    return lex_escaped_char_in_name(parser, width, out_name_buf);
  }

  bool is_handled = false;
  err = lex_code_escape_in_name(parser, escape_bytes, width, code, out_name_buf, &is_handled);
  if (err != NK_SUCCESS || is_handled) {
    return err;
  }
  err = lex_char_escape(parser, escape_bytes, false, &code);  // no back reference in a name
  if (err != NK_SUCCESS) {
    return err;
  }
  return append_escaped_code_to_name(
    parser,
    out_name_buf,
    code,
    escape_bytes,
    ink_bytes_len(escape_bytes, parser->pattern_bytes_cursor)
  );
}

/**
 * In a name of a group, an unescaped `)` ends the name unterminated, as it
 * closes the group. The caller sets the span of the error.
 */
nk_error_t ink_lex_name(
  ink_parser_t* parser,
  uint32_t terminator,
  const uint8_t* limit,
  bool is_group_name,
  ink_pbuf_t* out_name_buf,
  nk_error_t unterminated_error
) {
  out_name_buf->type = INK_PBUF_VIEW;
  out_name_buf->bytes = parser->pattern_bytes_cursor;
  out_name_buf->bytes_len = 0;

  while (!is_at_end(parser)) {
    if (limit != NULL && parser->pattern_bytes_cursor >= limit) {
      return NK_SUCCESS;
    }

    if (
      parser->ascii_compatible && out_name_buf->type == INK_PBUF_VIEW &&
      ink_bytes_end(out_name_buf->bytes, out_name_buf->bytes_len) == parser->pattern_bytes_cursor
    ) {
      const uint8_t* cursor = parser->pattern_bytes_cursor;
      const uint8_t* end = limit != NULL && limit < parser->pattern_bytes_end ? limit : parser->pattern_bytes_end;
      while (cursor < end && *cursor < 0x80 && *cursor != terminator && *cursor != '\\' &&
             !(is_group_name && *cursor == ')')) {
        cursor++;
      }
      if (cursor != parser->pattern_bytes_cursor) {
        out_name_buf->bytes_len += (size_t)(cursor - parser->pattern_bytes_cursor);
        parser->pattern_bytes_cursor = cursor;
        if (cursor < end && *cursor < 0x80 && *cursor == terminator) {
          return NK_SUCCESS;
        }
        continue;
      }
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (code == terminator) {
      parser->pattern_bytes_cursor -= width;
      return NK_SUCCESS;
    }

    if (is_group_name && code == ')') {
      parser->pattern_bytes_cursor -= width;
      return unterminated_error;
    }

    if (code == '\\') {
      const uint8_t* escape_bytes = parser->pattern_bytes_cursor - width;
      if (parser->pattern_bytes_cursor >= parser->pattern_bytes_end) {
        return unterminated_error;
      }
      err = ink_lex_escape_in_name(parser, escape_bytes, out_name_buf);
      if (err != NK_SUCCESS) {
        return err;
      }
      continue;
    }

    ink_pbuf_t literal_pbuf = {
      .type = INK_PBUF_VIEW,
      .bytes = parser->pattern_bytes_cursor - width,
      .bytes_len = (size_t)width
    };
    err = ink_pbuf_append(&parser->arena, out_name_buf, &literal_pbuf);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  return unterminated_error;
}

nk_error_t ink_lex_pending_code(ink_parser_t* parser, token_t* out_token) {
  uint32_t code;
  bool is_unclosed_brace;
  const uint8_t* code_bytes;
  size_t code_bytes_len;
  nk_error_t err = lex_code_escape_in_brace(parser, &code, &is_unclosed_brace, &code_bytes, &code_bytes_len);
  if (err != NK_SUCCESS) {
    return err;
  }

  out_token->type = TK_CODE;
  out_token->data.code.value = code;
  out_token->data.code.is_given_up = take_given_up_code(parser);
  out_token->data.code.code_bytes = code_bytes;
  out_token->data.code.code_bytes_len = code_bytes_len;
  return NK_SUCCESS;
}

static inline bool lex_escaped_char_type(uint32_t code, token_t* out_token) {
  out_token->type = TK_CHAR_TYPE;
  switch (code) {
    case 'd':
      out_token->data.char_type.type = NK_CHAR_TYPE_DIGIT;
      out_token->data.char_type.is_positive = true;
      return true;
    case 'D':
      out_token->data.char_type.type = NK_CHAR_TYPE_DIGIT;
      out_token->data.char_type.is_positive = false;
      return true;
    case 'w':
      out_token->data.char_type.type = NK_CHAR_TYPE_WORD;
      out_token->data.char_type.is_positive = true;
      return true;
    case 'W':
      out_token->data.char_type.type = NK_CHAR_TYPE_WORD;
      out_token->data.char_type.is_positive = false;
      return true;
    case 's':
      out_token->data.char_type.type = NK_CHAR_TYPE_SPACE;
      out_token->data.char_type.is_positive = true;
      return true;
    case 'S':
      out_token->data.char_type.type = NK_CHAR_TYPE_SPACE;
      out_token->data.char_type.is_positive = false;
      return true;
    case 'h':
      out_token->data.char_type.type = NK_CHAR_TYPE_HEX_DIGIT;
      out_token->data.char_type.is_positive = true;
      return true;
    case 'H':
      out_token->data.char_type.type = NK_CHAR_TYPE_HEX_DIGIT;
      out_token->data.char_type.is_positive = false;
      return true;
    default:
      return false;
  }
}

/**
 * An escape of an ASCII letter or digit that has no meaning is the letter
 * itself with a warning, or an error under `(*strict_escapes)`. The letters are
 * kept for new escapes.
 */
static nk_error_t lex_unknown_escape(ink_parser_t* parser, uint32_t code, token_t* out_token) {
  nk_error_t err = report_unknown_escape(parser, out_token->span_bytes);
  if (err != NK_SUCCESS) {
    return err;
  }
  out_token->type = TK_CODE;
  out_token->data.code.value = code;
  out_token->data.code.is_given_up = false;
  out_token->data.code.code_bytes = out_token->span_bytes;
  out_token->data.code.code_bytes_len = ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor);
  return NK_SUCCESS;
}

/**
 * Spaces are a part of the name, also under `x`. The name is not looked up by the lexer.
 */
static nk_error_t lex_named_char_escape(ink_parser_t* parser, uint32_t code, token_t* out_token) {
  bool is_property = code != 'N';
  bool is_positive = code == 'p';

  size_t opening_bytes_len = ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor);

  if (is_property && !is_at_end(parser)) {
    int8_t negation_width;
    uint32_t negation_code;
    nk_error_t err = peek(parser, &negation_width, &negation_code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (negation_code == '^') {
      is_positive = !is_positive;
      parser->pattern_bytes_cursor += negation_width;
    }
  }

  const uint8_t* name_bytes = parser->pattern_bytes_cursor;

  nk_error_t unterminated = is_property ? NK_ERR_UNTERMINATED_CHAR_PROP : NK_ERR_UNTERMINATED_CHAR_NAME;
  ink_pbuf_t name_buf;
  nk_error_t err = ink_lex_name(parser, '}', NULL, false, &name_buf, unterminated);
  if (err != NK_SUCCESS) {
    if (err == unterminated) {
      set_error_span(parser, out_token->span_bytes, opening_bytes_len);
    }
    return err;
  }

  size_t name_bytes_len = ink_bytes_len(name_bytes, parser->pattern_bytes_cursor);
  int8_t brace_width;
  uint32_t brace_code;
  err = consume(parser, &brace_width, &brace_code);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (name_buf.bytes_len == 0) {
    set_error_span_to_current(parser, out_token->span_bytes);
    err = recover_from_error(parser, is_property ? NK_ERR_EMPTY_CHAR_PROP_NAME : NK_ERR_EMPTY_CHAR_NAME);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  if (is_property) {
    out_token->type = TK_CHAR_PROP;
    out_token->data.char_prop.is_positive = is_positive;
    out_token->data.char_prop.name_buf = name_buf;
    out_token->data.char_prop.name_bytes = name_bytes;
    out_token->data.char_prop.name_bytes_len = name_bytes_len;
  } else {
    out_token->type = TK_CHAR_NAME;
    out_token->data.char_name.name_buf = name_buf;
    out_token->data.char_name.name_bytes = name_bytes;
    out_token->data.char_name.name_bytes_len = name_bytes_len;
  }
  return NK_SUCCESS;
}

static nk_error_t lex_common_escape(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  int8_t width,
  uint32_t code,
  bool reads_back_refs,
  bool* out_is_handled,
  token_t* out_token
) {
  *out_is_handled = false;

  switch (code) {
    case 'u':
    {
      uint32_t escaped_code;
      bool is_unclosed_brace;
      const uint8_t* code_bytes;
      size_t code_bytes_len;
      nk_error_t err =
        lex_unicode_escape(parser, escape_bytes, &escaped_code, &is_unclosed_brace, &code_bytes, &code_bytes_len);
      if (err != NK_SUCCESS) {
        return err;
      }

      out_token->type = TK_CODE;
      out_token->data.code.value = escaped_code;
      out_token->data.code.is_given_up = take_given_up_code(parser);
      out_token->data.code.code_bytes = code_bytes;
      out_token->data.code.code_bytes_len = code_bytes_len;
      *out_is_handled = true;
      return NK_SUCCESS;
    }

    case '0':
    case '1':
    case '2':
    case '3':
    case '4':
    case '5':
    case '6':
    case '7':
    case 'x':
    case 'c':
    case 'C':
    case 'M':
    case 'n':
    case 't':
    case 'r':
    case 'f':
    case 'v':
    case 'a':
    case 'e':
    case 'b':  // only in a character class
    {
      parser->pattern_bytes_cursor -= width;

      uint32_t escaped_code;
      nk_error_t err = lex_char_escape(parser, escape_bytes, reads_back_refs, &escaped_code);
      if (err != NK_SUCCESS) {
        return err;
      }

      out_token->type = TK_CODE;
      out_token->data.code.value = escaped_code;
      out_token->data.code.is_given_up = take_given_up_code(parser);
      out_token->data.code.code_bytes = out_token->span_bytes;
      out_token->data.code.code_bytes_len = ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor);
      *out_is_handled = true;
      return NK_SUCCESS;
    }

    default:
      return NK_SUCCESS;
  }
}

/**
 * The escapes of one letter that have a meaning only out of a character class.
 */
static inline bool lex_escape_out_of_char_class(const ink_parser_t* parser, uint32_t code, token_t* out_token) {
  out_token->type = TK_ASSERTION;
  switch (code) {
    case 'X':
      out_token->type = TK_GRAPHEME_CLUSTER;
      return true;
    case 'K':
      out_token->type = TK_KEEP;
      return true;
    case 'R':
      out_token->type = TK_NEWLINE;
      return true;
    case 'b':
      out_token->data.assertion.type = NK_ASSERTION_TYPE_WORD_BOUNDARY;
      return true;
    case 'B':
      out_token->data.assertion.type = NK_ASSERTION_TYPE_NON_WORD_BOUNDARY;
      return true;
    case 'y':
    case 'Y':
      out_token->data.assertion.type =
        code == 'y' ? NK_ASSERTION_TYPE_GRAPHEME_BOUNDARY : NK_ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY;
      return parser->group.grapheme_cluster_boundaries;
    case 'A':
      out_token->data.assertion.type = NK_ASSERTION_TYPE_BEGIN_OF_STRING;
      return true;
    case 'z':
      out_token->data.assertion.type = NK_ASSERTION_TYPE_END_OF_STRING_STRICT;
      return true;
    case 'Z':
      out_token->data.assertion.type = NK_ASSERTION_TYPE_END_OF_STRING_LOOSE;
      return true;
    case 'G':
      out_token->data.assertion.type = NK_ASSERTION_TYPE_END_OF_PREVIOUS_MATCH;
      return true;
    default:
      return false;
  }
}

/**
 * Without `<` or `'`, `*out_terminator` is 0 and nothing is consumed, also no
 * line continuation.
 */
static nk_error_t consume_ref_target_open(ink_parser_t* parser, uint32_t* out_terminator) {
  *out_terminator = 0;
  const uint8_t* letter_end = parser->pattern_bytes_cursor;
  int8_t width = 0;
  uint32_t code = 0;
  if (!is_at_end(parser)) {
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  if (code != '<' && code != '\'') {
    parser->pattern_bytes_cursor = letter_end;
    return NK_SUCCESS;
  }
  parser->pattern_bytes_cursor += width;
  *out_terminator = code == '<' ? '>' : '\'';
  return NK_SUCCESS;
}

/**
 * After the first digit, a back reference or, with nothing more consumed, an
 * octal escape.
 */
static inline nk_error_t
lex_bare_back_ref(ink_parser_t* parser, int8_t width, uint32_t code, bool* out_is_back_ref, uint32_t* out_num) {
  *out_is_back_ref = false;
  if (code < '1' || code > '9') {
    return NK_SUCCESS;
  }
  const uint8_t* digit_end = parser->pattern_bytes_cursor;
  parser->pattern_bytes_cursor -= width;
  nk_error_t err = lex_bare_back_ref_num(parser, out_is_back_ref, out_num);
  if (err == NK_SUCCESS && !*out_is_back_ref) {
    parser->pattern_bytes_cursor = digit_end;
  }
  return err;
}

/**
 * The opening of the text of an escape, such as `\k<`, `\p{` and `\q{`. Without
 * it, the letter is an unknown escape.
 */
static inline nk_error_t
consume_escaped_text_open(ink_parser_t* parser, uint32_t code, lex_escape_place_t place, lex_escaped_text_t* out_text) {
  *out_text = (lex_escaped_text_t){.letter = code, .terminator = 0, .place = ESCAPE_IN_NAME};
  switch (code) {
    case 'k':
    case 'g':
      return place == ESCAPE_OUT_OF_CHAR_CLASS ? consume_ref_target_open(parser, &out_text->terminator) : NK_SUCCESS;
    case 'p':
    case 'P':
      break;
    case 'N':
      if (!parser->group.character_names) {
        return NK_SUCCESS;
      }
      break;
    case 'q':
      if (place != ESCAPE_IN_CHAR_CLASS || !parser->group.string_escapes) {
        return NK_SUCCESS;
      }
      out_text->place = ESCAPE_IN_CHAR_CLASS;
      break;
    default:
      return NK_SUCCESS;
  }
  bool has_brace;
  nk_error_t err = consume_escape_brace(parser, &has_brace);
  if (err == NK_SUCCESS && has_brace) {
    out_text->terminator = '}';
  }
  return err;
}

/**
 * After the `\` at `escape_bytes`, out of a name. Of an escape that opens a
 * text, only the opening is read, and `out_token` is not set.
 */
static nk_error_t lex_escape(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  lex_escape_place_t place,
  token_t* out_token,
  lex_escaped_text_t* out_text
) {
  out_text->terminator = 0;
  if (parser->pattern_bytes_cursor >= parser->pattern_bytes_end) {
    set_error_span_to_current(parser, escape_bytes);
    return NK_ERR_INCOMPLETE_ESCAPE;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = consume_raw(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (lex_escaped_char_type(code, out_token)) {
    return NK_SUCCESS;
  }
  bool out_of_char_class = place == ESCAPE_OUT_OF_CHAR_CLASS;
  if (out_of_char_class && lex_escape_out_of_char_class(parser, code, out_token)) {
    return NK_SUCCESS;
  }

  err = consume_escaped_text_open(parser, code, place, out_text);
  if (err != NK_SUCCESS || out_text->terminator != 0) {
    return err;
  }

  if (out_of_char_class) {
    bool is_back_ref;
    uint32_t num = 0;
    err = lex_bare_back_ref(parser, width, code, &is_back_ref, &num);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (is_back_ref) {
      out_token->type = TK_BACK_REF;
      out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_CAPTURE_NUM;
      out_token->data.back_ref.capture_num = num;
      out_token->data.back_ref.has_depth = false;
      out_token->data.back_ref.depth = 0;
      return NK_SUCCESS;
    }
  }

  if (code == 'x') {
    bool has_brace = false;
    err = consume_escape_brace(parser, &has_brace);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (has_brace) {
      uint32_t escaped_code;
      bool is_unclosed_brace;
      const uint8_t* code_bytes;
      size_t code_bytes_len;
      err = lex_code_escape_brace(
        parser,
        escape_bytes,
        HEX_ESCAPE_MAX_DIGITS,
        false,
        &escaped_code,
        &is_unclosed_brace,
        &code_bytes,
        &code_bytes_len
      );
      if (err != NK_SUCCESS) {
        return err;
      }
      out_token->type = TK_CODE;
      out_token->data.code.value = escaped_code;
      out_token->data.code.is_given_up = take_given_up_code(parser);
      out_token->data.code.code_bytes = code_bytes;
      out_token->data.code.code_bytes_len = code_bytes_len;
      return NK_SUCCESS;
    }
  }

  bool is_handled;
  err = lex_common_escape(parser, escape_bytes, width, code, out_of_char_class, &is_handled, out_token);
  if (err != NK_SUCCESS || is_handled) {
    return err;
  }
  if (is_ascii_alnum(code)) {
    return lex_unknown_escape(parser, code, out_token);
  }

  // `\` followed by `\r` alone is `\r`.
  out_token->type = TK_CODE;
  out_token->data.code.value = code;
  out_token->data.code.is_given_up = false;
  out_token->data.code.code_bytes = out_token->span_bytes;
  out_token->data.code.code_bytes_len = ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor);
  return NK_SUCCESS;
}

nk_error_t ink_lex_escape_in_char_class(ink_parser_t* parser, const uint8_t* escape_bytes, token_t* out_token) {
  lex_escaped_text_t text;
  nk_error_t err = lex_escape(parser, escape_bytes, ESCAPE_IN_CHAR_CLASS, out_token, &text);
  if (err != NK_SUCCESS || text.terminator == 0) {
    return err;
  }
  if (text.letter == 'q') {
    out_token->type = TK_STRING_DISJUNCTION_OPEN;
    return NK_SUCCESS;
  }
  return lex_named_char_escape(parser, text.letter, out_token);
}

nk_error_t ink_lex_escaped_token(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  token_t* out_token,
  lex_escaped_text_t* out_text
) {
  nk_error_t err = lex_escape(parser, escape_bytes, ESCAPE_OUT_OF_CHAR_CLASS, out_token, out_text);
  if (err != NK_SUCCESS || out_text->terminator == 0 || out_text->letter == 'k' || out_text->letter == 'g') {
    return err;
  }
  out_text->terminator = 0;
  return lex_named_char_escape(parser, out_text->letter, out_token);
}

nk_error_t ink_lex_code_in_brace(ink_parser_t* parser, token_t* out_token) {
  begin_token(parser, out_token);

  nk_error_t err =
    parser->code_escape_brace_bytes == NULL ? NK_ERR_PARSER_BUG : ink_lex_pending_code(parser, out_token);
  return finish_token(parser, out_token, err);
}

nk_error_t ink_lex_escape(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  lex_escape_place_t place,
  lex_escaped_text_t* out_text
) {
  if (place == ESCAPE_IN_NAME) {
    out_text->terminator = 0;
    if (parser->pattern_bytes_cursor >= parser->pattern_bytes_end) {
      set_error_span_to_current(parser, escape_bytes);
      return NK_ERR_INCOMPLETE_ESCAPE;
    }
    return ink_lex_escape_in_name(parser, escape_bytes, NULL);
  }

  token_t tok = {.span_bytes = escape_bytes};
  nk_error_t err = lex_escape(parser, escape_bytes, place, &tok, out_text);
  while (err == NK_SUCCESS && out_text->terminator == 0 && tok.type == TK_CODE) {
    bool is_valid;
    err = check_code(parser, &tok, &is_valid);
    if (err != NK_SUCCESS || parser->code_escape_brace_bytes == NULL) {
      return err;
    }
    err = ink_lex_code_in_brace(parser, &tok);
  }
  return err;
}
