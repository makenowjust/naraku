#ifndef NARAKU_INTERNAL_SYNTAX_LEX_CURSOR_H
#define NARAKU_INTERNAL_SYNTAX_LEX_CURSOR_H

#include <naraku/internal/lex.h>

const uint8_t* ink_lex_skip_line_continuations(const ink_parser_t* parser, const uint8_t* cursor);
nk_error_t
ink_lex_decimal_number(ink_parser_t* parser, uint32_t* out_value, uint32_t max_value, nk_error_t overflow_error);

static inline bool is_decimal_digit(uint32_t code) {
  return '0' <= code && code <= '9';
}

static inline bool is_ascii_letter(uint32_t code) {
  return ('A' <= code && code <= 'Z') || ('a' <= code && code <= 'z');
}

static inline bool is_ascii_alnum(uint32_t code) {
  return is_ascii_letter(code) || is_decimal_digit(code);
}

static inline void skip_line_continuations_here(ink_parser_t* parser) {
  if (parser->ascii_compatible && *parser->pattern_bytes_cursor != '\\') {
    return;
  }
  const uint8_t* bytes = ink_lex_skip_line_continuations(parser, parser->pattern_bytes_cursor);
  if (bytes != parser->pattern_bytes_cursor) {
    parser->line_continuations_bytes = parser->pattern_bytes_cursor;
    parser->pattern_bytes_cursor = bytes;
  }
}

static inline bool is_at_end(ink_parser_t* parser) {
  if (parser->pattern_bytes_cursor >= parser->pattern_bytes_end) {
    return true;
  }
  skip_line_continuations_here(parser);
  return parser->pattern_bytes_cursor >= parser->pattern_bytes_end;
}

/**
 * Read immediately after the `\` of an escape or after is_at_end has
 * already skipped line continuations. The caller checks the bounds.
 */
static inline nk_error_t peek_raw(ink_parser_t* parser, int8_t* out_width, uint32_t* out_code) {
  if (parser->pattern_bytes_cursor >= parser->pattern_bytes_end) {
    return NK_ERR_PARSER_BUG;
  }

  if (parser->ascii_compatible && *parser->pattern_bytes_cursor < 0x80) {
    *out_width = 1;
    *out_code = *parser->pattern_bytes_cursor;
    return NK_SUCCESS;
  }

  nk_char_t r = nk_scheme_next(
    parser->scheme,
    parser->pattern_bytes_cursor,
    (size_t)(parser->pattern_bytes_end - parser->pattern_bytes_cursor)
  );
  if (r.status != NK_CHAR_VALID) {
    set_error_span(
      parser,
      parser->pattern_bytes_cursor,
      invalid_char_len(parser->scheme, parser->pattern_bytes_cursor, parser->pattern_bytes_end)
    );
    return NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN;
  }

  *out_width = (int8_t)r.len;
  *out_code = r.code;
  return NK_SUCCESS;
}

/**
 * The caller checks the bounds.
 */
static inline nk_error_t peek(ink_parser_t* parser, int8_t* out_width, uint32_t* out_code) {
  if (parser->pattern_bytes_cursor < parser->pattern_bytes_end) {
    skip_line_continuations_here(parser);
  }
  return peek_raw(parser, out_width, out_code);
}

/**
 * The caller should check that `!is_at_end(parser)`.
 */
static inline nk_error_t consume(ink_parser_t* parser, int8_t* out_width, uint32_t* out_code) {
  nk_error_t err = peek(parser, out_width, out_code);
  if (err != NK_SUCCESS) {
    return err;
  }

  parser->pattern_bytes_cursor += *out_width;
  return NK_SUCCESS;
}

static inline nk_error_t consume_raw(ink_parser_t* parser, int8_t* out_width, uint32_t* out_code) {
  nk_error_t err = peek_raw(parser, out_width, out_code);
  if (err != NK_SUCCESS) {
    return err;
  }

  parser->pattern_bytes_cursor += *out_width;
  return NK_SUCCESS;
}

/**
 * Returns whether the pattern ends there.
 */
static inline bool begin_token(ink_parser_t* parser, token_t* out_token) {
  bool is_end = is_at_end(parser);
  out_token->span_bytes = parser->pattern_bytes_cursor;
  out_token->span_bytes_len = 0;
  return is_end;
}

static inline nk_error_t finish_token(ink_parser_t* parser, token_t* out_token, nk_error_t err) {
  if (err != NK_SUCCESS) {
    if (parser->error_bytes == NULL) {
      parser->error_bytes = parser->pattern_bytes_cursor;
      parser->error_bytes_len = 0;
    }
    return err;
  }

  // Leave line continuations skipped by look-ahead to the next token.
  const uint8_t* continuations_bytes = parser->line_continuations_bytes;
  if (
    continuations_bytes != NULL && continuations_bytes >= out_token->span_bytes &&
    continuations_bytes < parser->pattern_bytes_cursor &&
    ink_lex_skip_line_continuations(parser, continuations_bytes) == parser->pattern_bytes_cursor
  ) {
    parser->pattern_bytes_cursor = continuations_bytes;
  }
  out_token->span_bytes_len = ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor);
  return NK_SUCCESS;
}

#endif
