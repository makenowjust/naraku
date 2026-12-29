#include <naraku/internal/syntax/lex_tokens.h>

/**
 * Finds the end of a collating element `[.x.]` or an equivalence class
 * `[=x=]`: `NULL` if `delimiter` and `]` do not appear before another `[` or
 * `]`. Nothing is consumed.
 */
static const uint8_t* find_posix_bracket_end(ink_parser_t* parser, int8_t delimiter_width, uint32_t delimiter) {
  const uint8_t* cursor = parser->pattern_bytes_cursor + delimiter_width;
  bool follows_delimiter = false;

  while (cursor < parser->pattern_bytes_end) {
    nk_char_t r = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
    if (r.status != NK_CHAR_VALID) {
      return NULL;
    }

    if (r.code == ']') {
      return follows_delimiter ? cursor + r.len : NULL;
    }
    if (r.code == '[') {
      return NULL;
    }

    const uint8_t* continuations_end = r.code == '\\' ? ink_lex_skip_line_continuations(parser, cursor) : cursor;
    if (continuations_end != cursor) {
      cursor = continuations_end;
      continue;
    }

    follows_delimiter = r.code == delimiter;
    cursor += r.len;

    if (r.code == '\\' && cursor < parser->pattern_bytes_end) {
      nk_char_t next = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
      if (next.status != NK_CHAR_VALID) {
        return NULL;
      }
      cursor += next.len;
    }
  }

  return NULL;
}

static nk_error_t lex_posix_bracket_name(
  ink_parser_t* parser,
  bool* out_is_closed,
  ink_pbuf_t* out_name_buf,
  const uint8_t** out_name_end
) {
  *out_is_closed = false;
  out_name_buf->type = INK_PBUF_VIEW;
  out_name_buf->bytes = parser->pattern_bytes_cursor;
  out_name_buf->bytes_len = 0;

  while (!is_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
    const uint8_t* char_bytes = parser->pattern_bytes_cursor - width;

    if (code == '[' || code == ']') {
      return NK_SUCCESS;  // unclosed
    }

    if (code == ':') {
      if (is_at_end(parser)) {
        return NK_SUCCESS;  // unclosed
      }

      int8_t bracket_width;
      uint32_t bracket_code;
      err = peek(parser, &bracket_width, &bracket_code);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (bracket_code == ']') {
        *out_name_end = char_bytes;
        parser->pattern_bytes_cursor += bracket_width;
        *out_is_closed = true;
        return NK_SUCCESS;
      }
    }

    if (code == '\\') {
      const uint8_t* escape_bytes = char_bytes;
      if (parser->pattern_bytes_cursor >= parser->pattern_bytes_end) {
        set_error_span_to_current(parser, escape_bytes);
        return NK_ERR_INCOMPLETE_ESCAPE;
      }
      err = ink_lex_escape_in_name(parser, escape_bytes, out_name_buf);
      if (err != NK_SUCCESS) {
        return err;
      }
      continue;
    }

    // After `:`, the look-ahead for `]` may have passed over line
    // continuations.
    ink_pbuf_t literal_pbuf = {.type = INK_PBUF_VIEW, .bytes = char_bytes, .bytes_len = (size_t)width};
    err = ink_pbuf_append(&parser->arena, out_name_buf, &literal_pbuf);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  return NK_SUCCESS;  // unclosed
}

typedef struct poxis_char_class_entry {
  const uint8_t* name;
  nk_posix_bracket_t char_class;
} posix_bracket_entry_t;

static const posix_bracket_entry_t posix_bracket_entries[] = {
  {(const uint8_t*)"alnum", NK_POSIX_BRACKET_ALNUM},
  {(const uint8_t*)"alpha", NK_POSIX_BRACKET_ALPHA},
  {(const uint8_t*)"blank", NK_POSIX_BRACKET_BLANK},
  {(const uint8_t*)"cntrl", NK_POSIX_BRACKET_CNTRL},
  {(const uint8_t*)"digit", NK_POSIX_BRACKET_DIGIT},
  {(const uint8_t*)"graph", NK_POSIX_BRACKET_GRAPH},
  {(const uint8_t*)"lower", NK_POSIX_BRACKET_LOWER},
  {(const uint8_t*)"print", NK_POSIX_BRACKET_PRINT},
  {(const uint8_t*)"punct", NK_POSIX_BRACKET_PUNCT},
  {(const uint8_t*)"space", NK_POSIX_BRACKET_SPACE},
  {(const uint8_t*)"upper", NK_POSIX_BRACKET_UPPER},
  {(const uint8_t*)"xdigit", NK_POSIX_BRACKET_XDIGIT},
  {(const uint8_t*)"ascii", NK_POSIX_BRACKET_ASCII},
  {(const uint8_t*)"word", NK_POSIX_BRACKET_WORD},
};

static nk_error_t name_to_posix_bracket(
  nk_scheme_t scheme,
  const uint8_t* name_bytes,
  size_t name_bytes_len,
  nk_posix_bracket_t* out_char_class
) {
  if (name_bytes_len == 0) {
    return NK_ERR_EMPTY_POSIX_BRACKET_NAME;
  }

  const uint8_t* name_end = name_bytes + name_bytes_len;
  for (size_t i = 0; i < sizeof(posix_bracket_entries) / sizeof(posix_bracket_entry_t); i++) {
    const posix_bracket_entry_t* entry = &posix_bracket_entries[i];
    const uint8_t* entry_cursor = entry->name;
    const uint8_t* name_cursor = name_bytes;
    while (*entry_cursor != '\0' && name_cursor < name_end) {
      nk_char_t r = nk_scheme_next(scheme, name_cursor, (size_t)(name_end - name_cursor));
      if (r.status == NK_CHAR_INCOMPLETE) {
        return NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN;
      }
      if (r.status == NK_CHAR_INVALID) {
        return NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN;
      }

      if (r.code != *entry_cursor) {
        break;
      }

      entry_cursor++;
      name_cursor += r.len;
    }

    if (*entry_cursor == '\0' && name_cursor == name_end) {
      *out_char_class = entry->char_class;
      return NK_SUCCESS;
    }
  }

  return NK_ERR_INVALID_POSIX_BRACKET_NAME;
}

// Nothing is consumed.
static nk_error_t peek_doubled(ink_parser_t* parser, uint32_t c, bool* out_is_doubled) {
  *out_is_doubled = false;
  const uint8_t* pattern_bytes_backup = parser->pattern_bytes_cursor;
  for (int i = 0; i < 2; i++) {
    if (is_at_end(parser)) {
      parser->pattern_bytes_cursor = pattern_bytes_backup;
      return NK_SUCCESS;
    }
    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS || code != c) {
      parser->pattern_bytes_cursor = pattern_bytes_backup;
      return err;
    }
  }
  parser->pattern_bytes_cursor = pattern_bytes_backup;
  *out_is_doubled = true;
  return NK_SUCCESS;
}

// Nothing is consumed.
static nk_error_t peek_char_class_operator(ink_parser_t* parser, bool* out_is_operator) {
  nk_error_t err = peek_doubled(parser, '&', out_is_operator);
  if (err != NK_SUCCESS || *out_is_operator || !parser->group.class_sets) {
    return err;
  }
  err = peek_doubled(parser, '-', out_is_operator);
  if (err != NK_SUCCESS || *out_is_operator) {
    return err;
  }
  return peek_doubled(parser, '~', out_is_operator);
}

static nk_error_t lex_in_char_class_impl(ink_parser_t* parser, token_t* out_token, lex_cc_state_t state) {
  bool is_end = begin_token(parser, out_token);

  if (parser->code_escape_brace_bytes != NULL) {
    return ink_lex_pending_code(parser, out_token);
  }

  if (is_end) {
    out_token->type = TK_END;
    return NK_SUCCESS;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = consume(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  const uint8_t* char_end = parser->pattern_bytes_cursor;

  switch (code) {
    case '^':
      if (state == CC_STATE_BEGIN) {
        out_token->type = TK_CHAR_CLASS_NEGATION;
        return NK_SUCCESS;
      }
      break;
    case '-':
    {
      // The look-ahead consumes nothing, also no line continuation.
      const uint8_t* hyphen_end = parser->pattern_bytes_cursor;
      if (parser->group.class_sets && !is_at_end(parser)) {
        int8_t next_width;
        uint32_t next_code;
        nk_error_t err = peek(parser, &next_width, &next_code);
        if (err != NK_SUCCESS) {
          return err;
        }
        if (next_code == '-') {
          parser->pattern_bytes_cursor += next_width;
          out_token->type = TK_CHAR_CLASS_DIFFERENCE;
          return NK_SUCCESS;
        }
      }

      bool is_range_hyphen = state == CC_STATE_HAS_RANGE_BEGIN;
      bool is_first = state == CC_STATE_BEGIN || state == CC_STATE_BEGIN_AFTER_NEGATION;
      bool is_last = false;

      if (is_at_end(parser)) {
        is_range_hyphen = false;
        is_last = true;
      } else {
        int8_t next_width;
        uint32_t next_code;
        nk_error_t err = peek(parser, &next_width, &next_code);
        if (err != NK_SUCCESS) {
          parser->pattern_bytes_cursor = hyphen_end;
          return err;
        }

        if (next_code == ']') {
          is_range_hyphen = false;
          is_last = true;
        }
        bool is_before_operator;
        err = peek_char_class_operator(parser, &is_before_operator);
        if (err != NK_SUCCESS) {
          parser->pattern_bytes_cursor = hyphen_end;
          return err;
        }
        if (is_before_operator) {
          is_range_hyphen = false;
        }
      }
      parser->pattern_bytes_cursor = hyphen_end;

      if (is_range_hyphen) {
        out_token->type = TK_CHAR_CLASS_RANGE_HYPHEN;
        return NK_SUCCESS;
      }

      if (!is_first && !is_last && state != CC_STATE_AFTER_LEADING_NESTED_CLASSES) {
        report_warning(
          parser,
          NK_WARN_LITERAL_HYPHEN_IN_CHAR_CLASS,
          out_token->span_bytes,
          ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor)
        );
      }

      out_token->type = TK_CHAR_CLASS_LITERAL_HYPHEN;
      out_token->data.literal_hyphen.is_first = is_first;
      out_token->data.literal_hyphen.is_last = is_last;

      return NK_SUCCESS;
    }
    case '&':
    {
      if (is_at_end(parser)) {
        break;
      }

      int8_t next_width;
      uint32_t next_code;
      nk_error_t err = peek(parser, &next_width, &next_code);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (next_code == '&') {
        parser->pattern_bytes_cursor += next_width;
        out_token->type = TK_CHAR_CLASS_INTERSECTION;
        return NK_SUCCESS;
      }
      break;
    }
    case '~':
    {
      if (!parser->group.class_sets || is_at_end(parser)) {
        break;
      }

      int8_t next_width;
      uint32_t next_code;
      nk_error_t err = peek(parser, &next_width, &next_code);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (next_code == '~') {
        parser->pattern_bytes_cursor += next_width;
        out_token->type = TK_CHAR_CLASS_SYMMETRIC_DIFFERENCE;
        return NK_SUCCESS;
      }
      break;
    }
    case '[':
    {
      if (is_at_end(parser)) {
        out_token->type = TK_CHAR_CLASS_OPEN;
        return NK_SUCCESS;
      }

      int8_t colon_width;
      uint32_t colon_code;
      nk_error_t err = peek(parser, &colon_width, &colon_code);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (colon_code == ':') {
        const uint8_t* pattern_bytes_backup = parser->pattern_bytes_cursor;
        parser->pattern_bytes_cursor += colon_width;

        const uint8_t* name_bytes_for_error_report = parser->pattern_bytes_cursor;

        bool is_positive = true;
        if (!is_at_end(parser)) {
          int8_t negate_width;
          uint32_t negate_code;
          nk_error_t err = peek(parser, &negate_width, &negate_code);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (negate_code == '^') {
            parser->pattern_bytes_cursor += negate_width;
            name_bytes_for_error_report = parser->pattern_bytes_cursor;
            is_positive = false;
          }
        }

        bool is_closed = false;
        ink_pbuf_t name_buf;
        const uint8_t* name_end;
        nk_error_t err = lex_posix_bracket_name(parser, &is_closed, &name_buf, &name_end);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (is_closed) {
          nk_posix_bracket_t char_class;
          nk_error_t err = name_to_posix_bracket(parser->scheme, name_buf.bytes, name_buf.bytes_len, &char_class);
          if (err == NK_ERR_EMPTY_POSIX_BRACKET_NAME) {
            set_error_span_to_current(parser, out_token->span_bytes);
          } else if (err != NK_SUCCESS) {
            set_error_span(parser, name_bytes_for_error_report, ink_bytes_len(name_bytes_for_error_report, name_end));
          }
          if (err == NK_ERR_EMPTY_POSIX_BRACKET_NAME || err == NK_ERR_INVALID_POSIX_BRACKET_NAME) {
            err = recover_from_error(parser, err);
            char_class = NK_POSIX_BRACKET_ALNUM;  // any, for the class given up
          }
          if (err != NK_SUCCESS) {
            return err;
          }

          out_token->type = TK_POSIX_BRACKET;
          out_token->data.posix_bracket.is_positive = is_positive;
          out_token->data.posix_bracket.char_class = char_class;
          return NK_SUCCESS;
        }

        parser->pattern_bytes_cursor = pattern_bytes_backup;
      }

      if (colon_code == '.' || colon_code == '=') {
        const uint8_t* bracket_end = find_posix_bracket_end(parser, colon_width, colon_code);
        if (bracket_end != NULL) {
          set_error_span(parser, out_token->span_bytes, ink_bytes_len(out_token->span_bytes, bracket_end));
          nk_error_t err = recover_from_error(parser, NK_ERR_UNSUPPORTED_POSIX_BRACKET);
          if (err != NK_SUCCESS) {
            return err;
          }
          parser->pattern_bytes_cursor = bracket_end;
          out_token->type = TK_POSIX_BRACKET;  // any, for the bracket given up
          out_token->data.posix_bracket.is_positive = true;
          out_token->data.posix_bracket.char_class = NK_POSIX_BRACKET_ALNUM;
          return NK_SUCCESS;
        }
      }

      // Onigmo treats `[` as a literal if `:]` comes 21 or more characters
      // after `[:`. Naraku does not, as the rule needs O(N^2) parsing time.

      out_token->type = TK_CHAR_CLASS_OPEN;
      return NK_SUCCESS;
    }
    case ']':
      if ((state != CC_STATE_BEGIN && state != CC_STATE_BEGIN_AFTER_NEGATION) || is_at_end(parser)) {
        out_token->type = TK_CHAR_CLASS_CLOSE;
        return NK_SUCCESS;
      }
      report_warning(
        parser,
        NK_WARN_LITERAL_RIGHT_BRACKET_IN_CHAR_CLASS,
        out_token->span_bytes,
        ink_bytes_len(out_token->span_bytes, char_end)
      );
      break;
    case '\\':
      return ink_lex_escape_in_char_class(parser, parser->pattern_bytes_cursor - width, out_token);
  }

  // Without what a look-ahead passed over.
  parser->pattern_bytes_cursor = char_end;
  out_token->type = TK_CHAR_CLASS_LITERAL_CODE;
  out_token->data.code.value = code;
  out_token->data.code.code_bytes = out_token->span_bytes;
  out_token->data.code.code_bytes_len = ink_bytes_len(out_token->span_bytes, char_end);

  return NK_SUCCESS;
}

nk_error_t ink_lex_in_char_class(ink_parser_t* parser, token_t* out_token, lex_cc_state_t state) {
  return finish_token(parser, out_token, lex_in_char_class_impl(parser, out_token, state));
}

// In a string disjunction, the characters but `\`, `|` and `}` are
// themselves, and the escapes are those of a class.
static nk_error_t lex_in_string_disjunction_impl(ink_parser_t* parser, token_t* out_token) {
  bool is_end = begin_token(parser, out_token);

  if (parser->code_escape_brace_bytes != NULL) {
    return ink_lex_pending_code(parser, out_token);
  }

  if (is_end) {
    out_token->type = TK_END;
    return NK_SUCCESS;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = consume(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  switch (code) {
    case '|':
      out_token->type = TK_STRING_DISJUNCTION_ALT;
      return NK_SUCCESS;
    case '}':
      out_token->type = TK_STRING_DISJUNCTION_CLOSE;
      return NK_SUCCESS;
    case '\\':
      // `\q{` in it is a set, which the parser does not take.
      return ink_lex_escape_in_char_class(parser, parser->pattern_bytes_cursor - width, out_token);
    default:
      break;
  }

  out_token->type = TK_CHAR_CLASS_LITERAL_CODE;
  out_token->data.code.value = code;
  out_token->data.code.code_bytes = out_token->span_bytes;
  out_token->data.code.code_bytes_len = ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor);
  return NK_SUCCESS;
}

nk_error_t ink_lex_in_string_disjunction(ink_parser_t* parser, token_t* out_token) {
  return finish_token(parser, out_token, lex_in_string_disjunction_impl(parser, out_token));
}
