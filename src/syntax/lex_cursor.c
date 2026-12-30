#include <naraku/internal/syntax/lex_cursor.h>

// A line continuation, `\` followed by a newline, is dropped wherever it is
// written. Only the character right after the `\` of an escape is read as it
// is written. A span over a line continuation takes it in.

const uint8_t* ink_lex_skip_line_continuations(const ink_parser_t* parser, const uint8_t* cursor) {
  const uint8_t* end = parser->pattern_bytes_end;
  if (parser->ascii_compatible) {
    // A byte 0x5C after the first byte of a character, as in Shift_JIS, is
    // not `\`.
    while (cursor < end && *cursor == '\\') {
      const uint8_t* next = cursor + 1;
      if (next < end && *next == '\r') {
        next++;
      }
      if (next >= end || *next != '\n') {
        break;
      }
      cursor = next + 1;
    }
    return cursor;
  }

  while (cursor < end) {
    nk_char_t r = nk_scheme_next(parser->scheme, cursor, (size_t)(end - cursor));
    if (r.status != NK_CHAR_VALID || r.code != '\\') {
      return cursor;
    }
    const uint8_t* next = cursor + r.len;
    if (next >= end) {
      return cursor;
    }
    r = nk_scheme_next(parser->scheme, next, (size_t)(end - next));
    if (r.status == NK_CHAR_VALID && r.code == '\r') {
      next += r.len;
      if (next >= end) {
        return cursor;
      }
      r = nk_scheme_next(parser->scheme, next, (size_t)(end - next));
    }
    if (r.status != NK_CHAR_VALID || r.code != '\n') {
      return cursor;
    }
    cursor = next + r.len;
  }
  return cursor;
}

nk_error_t
ink_lex_decimal_number(ink_parser_t* parser, uint32_t* out_value, uint32_t max_value, nk_error_t overflow_error) {
  *out_value = 0;
  const uint8_t* num_begin = parser->pattern_bytes_cursor;

  while (!is_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (!is_decimal_digit(code)) {
      break;
    }

    uint32_t digit_value = code - '0';

    if (*out_value > max_value / 10 || (*out_value == max_value / 10 && digit_value > max_value % 10)) {
      if (overflow_error != NK_ERR_INTERNAL_ERROR) {
        const uint8_t* overflow_bytes = parser->pattern_bytes_cursor;
        while (!is_at_end(parser)) {
          err = peek(parser, &width, &code);
          if (err != NK_SUCCESS || !is_decimal_digit(code)) {
            break;
          }
          parser->pattern_bytes_cursor += width;
        }
        set_error_span_to_current(parser, num_begin);
        parser->pattern_bytes_cursor = overflow_bytes;
      }
      return overflow_error;
    }

    *out_value = *out_value * 10 + digit_value;
    parser->pattern_bytes_cursor += width;
  }

  return NK_SUCCESS;
}
