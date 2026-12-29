#include <naraku/internal/attributes.h>
#include <naraku/internal/syntax/lex_tokens.h>

static nk_error_t
recover_from_too_large_number(ink_parser_t* parser, nk_error_t err, uint32_t max_value, uint32_t* out_value) {
  if (err != NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER || !parser->recovers_errors) {
    return err;
  }
  const uint8_t* digits_end = ink_bytes_end(parser->error_bytes, parser->error_bytes_len);
  err = recover_from_error(parser, err);
  if (err != NK_SUCCESS) {
    return err;
  }
  parser->pattern_bytes_cursor = digits_end;
  *out_value = max_value;
  return NK_SUCCESS;
}

static nk_error_t lex_bounded_quantifier(
  ink_parser_t* parser,
  const uint8_t* quantifier_begin,
  uint32_t* out_min,
  bool* out_has_max,
  uint32_t* out_max,
  bool* out_is_incomplete,
  bool* out_allows_reluctant
) {
  *out_min = *out_max = 0;
  *out_has_max = false;
  *out_is_incomplete = *out_allows_reluctant = true;

  if (is_at_end(parser)) {
    return NK_SUCCESS;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  bool has_explicit_min = false;
  if ('0' <= code && code <= '9') {
    nk_error_t err =
      ink_lex_decimal_number(parser, out_min, parser->limits.max_interval_bound, NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER);
    err = recover_from_too_large_number(parser, err, parser->limits.max_interval_bound, out_min);
    if (err != NK_SUCCESS) {
      return err;
    }
    has_explicit_min = true;

    if (is_at_end(parser)) {
      return NK_SUCCESS;
    }

    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
  } else if (code == ',') {
    *out_min = 0;
  } else {
    return NK_SUCCESS;
  }

  if (code == ',') {
    parser->pattern_bytes_cursor += width;

    if (is_at_end(parser)) {
      return NK_SUCCESS;
    }

    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if ('0' <= code && code <= '9') {
      nk_error_t err = ink_lex_decimal_number(
        parser,
        out_max,
        parser->limits.max_interval_bound,
        NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER
      );
      err = recover_from_too_large_number(parser, err, parser->limits.max_interval_bound, out_max);
      if (err != NK_SUCCESS) {
        return err;
      }
      *out_has_max = true;

      if (is_at_end(parser)) {
        return NK_SUCCESS;
      }

      err = peek(parser, &width, &code);
      if (err != NK_SUCCESS) {
        return err;
      }
    } else {
      if (!has_explicit_min) {
        return NK_SUCCESS;
      }
      *out_has_max = false;
    }
  } else {
    if (!has_explicit_min) {
      return NK_SUCCESS;
    }
    *out_allows_reluctant = false;
    *out_has_max = true;
    *out_max = *out_min;
  }

  if (code != '}') {
    return NK_SUCCESS;  // incomplete quantifier, read as literal characters
  }

  parser->pattern_bytes_cursor += width;

  // The order of the numbers is checked only for a complete quantifier.
  if (*out_has_max && *out_min > *out_max) {
    set_error_span_to_current(parser, quantifier_begin);
    err = recover_from_error(parser, NK_ERR_NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  *out_is_incomplete = false;
  return NK_SUCCESS;
}

// A mark that is not allowed is left for the next token (`a{2}?` is
// `(?:a{2})?`).
static nk_error_t lex_quantifier_type(
  ink_parser_t* parser,
  nk_quantifier_type_t* out_type,
  bool allows_reluctant,
  bool allows_possessive
) {
  *out_type = NK_QUANTIFIER_TYPE_GREEDY;

  if (is_at_end(parser)) {
    return NK_SUCCESS;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (allows_reluctant && code == '?') {
    *out_type = NK_QUANTIFIER_TYPE_RELUCTANT;
    parser->pattern_bytes_cursor += width;
  } else if (allows_possessive && code == '+') {
    *out_type = NK_QUANTIFIER_TYPE_POSSESSIVE;
    parser->pattern_bytes_cursor += width;
  }

  return NK_SUCCESS;
}

static nk_error_t skip_inline_flag_in_error(ink_parser_t* parser, int8_t width, nk_error_t err) {
  set_error_span(parser, parser->pattern_bytes_cursor, (size_t)width);
  err = recover_from_error(parser, err);
  if (err == NK_SUCCESS) {
    parser->pattern_bytes_cursor += width;
  }
  return err;
}

static nk_error_t lex_inline_flags(
  ink_parser_t* parser,
  const uint8_t* group_specifier_begin,
  int8_t width,
  uint32_t code,
  token_t* out_token
) {
  out_token->data.flags.extended_mode = parser->group.extended_mode;
  out_token->data.flags.ignore_case = parser->group.ignore_case;
  out_token->data.flags.dot_allows_newline = parser->group.dot_allows_newline;
  out_token->data.flags.char_type_is_ascii_only = parser->group.char_type_is_ascii_only;
  out_token->data.flags.posix_bracket_is_ascii_only = parser->group.posix_bracket_is_ascii_only;
  out_token->data.flags.has_flags = false;

  bool is_positive = true;
  for (;;) {
    if (code != '-' && code != ':' && code != ')') {
      out_token->data.flags.has_flags = true;
    }
    nk_error_t err = NK_SUCCESS;
    switch (code) {
      case 'i':
        parser->pattern_bytes_cursor += width;
        out_token->data.flags.ignore_case = is_positive;
        break;
      case 'm':
        parser->pattern_bytes_cursor += width;
        out_token->data.flags.dot_allows_newline = is_positive;
        break;
      case 'x':
        parser->pattern_bytes_cursor += width;
        out_token->data.flags.extended_mode = is_positive;
        break;
      case 'd':
      case 'a':
      case 'u':
        if (!is_positive) {
          err = skip_inline_flag_in_error(parser, width, NK_ERR_NON_BOOLEAN_INLINE_FLAG);
          break;
        }
        parser->pattern_bytes_cursor += width;
        out_token->data.flags.char_type_is_ascii_only = code != 'u';
        out_token->data.flags.posix_bracket_is_ascii_only = code == 'a';
        break;
      case '-':
        if (!is_positive) {
          report_warning(parser, NK_WARN_REDUNDANT_INLINE_FLAG_MINUS, parser->pattern_bytes_cursor, (size_t)width);
        }
        parser->pattern_bytes_cursor += width;
        is_positive = false;
        break;
      case ':':
      case ')':
        parser->pattern_bytes_cursor += width;
        out_token->type = code == ':' ? TK_FLAG_GROUP_OPEN : TK_INLINE_FLAGS;
        return NK_SUCCESS;
      default:
        if (!is_ascii_letter(code)) {
          set_error_span(parser, parser->pattern_bytes_cursor, (size_t)width);
          return NK_ERR_UNDEFINED_INLINE_FLAG;
        }
        err = skip_inline_flag_in_error(parser, width, NK_ERR_UNDEFINED_INLINE_FLAG);
        break;
    }
    if (err != NK_SUCCESS) {
      return err;
    }
    if (is_at_end(parser)) {
      set_error_span_to_current(parser, group_specifier_begin);
      return NK_ERR_UNTERMINATED_GROUP;
    }
    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
}

// Up to and with `terminator`. A `\` goes with the character after it, but a
// line continuation is dropped: `\\` followed by a newline ends a comment of
// the extended mode, and `\` followed by it does not.
static nk_error_t skip_comment(ink_parser_t* parser, uint32_t terminator, bool* out_is_closed) {
  *out_is_closed = false;
  while (!is_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (code == terminator) {
      *out_is_closed = true;
      return NK_SUCCESS;
    }
    if (code == '\\' && parser->pattern_bytes_cursor < parser->pattern_bytes_end) {
      err = consume_raw(parser, &width, &code);
      if (err != NK_SUCCESS) {
        return err;
      }
    }
  }
  return NK_SUCCESS;
}

nk_error_t ink_lex_skip_extended_comment(ink_parser_t* parser) {
  bool is_closed;
  return skip_comment(parser, '\n', &is_closed);
}

nk_error_t ink_lex_skip_comment_group(ink_parser_t* parser, bool* out_is_closed) {
  return skip_comment(parser, ')', out_is_closed);
}

static nk_error_t lex_impl(ink_parser_t* parser, token_t* out_token) {
  if (parser->code_escape_brace_bytes != NULL) {
    begin_token(parser, out_token);
    return ink_lex_pending_code(parser, out_token);
  }

  bool retry = true;

  while (retry) {
    retry = false;

    if (begin_token(parser, out_token)) {
      out_token->type = TK_END;
      return NK_SUCCESS;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = consume_raw(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    switch (code) {
      case ' ':
      case '\t':
      case '\n':
      case '\v':
      case '\f':
      case '\r':
        if (parser->group.extended_mode) {
          retry = true;
          continue;
        }
        break;

      case '#':
        if (parser->group.extended_mode) {
          err = ink_lex_skip_extended_comment(parser);
          if (err != NK_SUCCESS) {
            return err;
          }
          retry = true;
          continue;
        }
        break;

      case '[':
        out_token->type = TK_CHAR_CLASS_OPEN;
        return NK_SUCCESS;

      case '.':
        out_token->type = TK_DOT;
        return NK_SUCCESS;

      case '^':
        out_token->type = TK_ASSERTION;
        out_token->data.assertion.type = NK_ASSERTION_TYPE_BEGIN_OF_LINE;
        return NK_SUCCESS;

      case '$':
        out_token->type = TK_ASSERTION;
        out_token->data.assertion.type = NK_ASSERTION_TYPE_END_OF_LINE;
        return NK_SUCCESS;

      case '|':
        out_token->type = TK_ALT;
        return NK_SUCCESS;

      case '*':
      case '+':
      case '?':
        out_token->type = TK_QUANTIFIER;
        out_token->data.quantifier.min = code == '+' ? 1 : 0;
        out_token->data.quantifier.has_max = code == '?';
        out_token->data.quantifier.max = out_token->data.quantifier.has_max ? 1 : 0;
        return lex_quantifier_type(parser, &out_token->data.quantifier.type, true, true);

      case '{':
      {
        const uint8_t* pattern_bytes_backup = parser->pattern_bytes_cursor;

        out_token->type = TK_QUANTIFIER;

        bool is_incomplete;
        bool allows_reluctant;
        nk_error_t err = lex_bounded_quantifier(
          parser,
          out_token->span_bytes,
          &out_token->data.quantifier.min,
          &out_token->data.quantifier.has_max,
          &out_token->data.quantifier.max,
          &is_incomplete,
          &allows_reluctant
        );
        if (err != NK_SUCCESS) {
          return err;
        }

        if (is_incomplete) {
          parser->pattern_bytes_cursor = pattern_bytes_backup;
          break;
        }

        err = lex_quantifier_type(
          parser,
          &out_token->data.quantifier.type,
          allows_reluctant,
          parser->group.possessive_intervals
        );
        if (err != NK_SUCCESS) {
          return err;
        }
        return NK_SUCCESS;
      }

      case '(':
      {
        const uint8_t* group_open_begin = parser->pattern_bytes_cursor - width;
        if (!is_at_end(parser)) {
          int8_t width;
          uint32_t code;
          nk_error_t err = peek(parser, &width, &code);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (code == '*') {
            parser->pattern_bytes_cursor += width;
            return ink_lex_switch(parser, group_open_begin, out_token);
          }

          if (code == '?') {
            const uint8_t* group_specifier_begin = group_open_begin;
            parser->pattern_bytes_cursor += width;

            if (is_at_end(parser)) {
              set_error_span_to_current(parser, group_specifier_begin);
              return NK_ERR_UNTERMINATED_GROUP;
            }

            err = peek(parser, &width, &code);
            if (err != NK_SUCCESS) {
              return err;
            }

            switch (code) {
              case '#':
              {
                parser->pattern_bytes_cursor += width;
                size_t comment_head_len = ink_bytes_len(group_specifier_begin, parser->pattern_bytes_cursor);
                bool is_closed;
                err = ink_lex_skip_comment_group(parser, &is_closed);
                if (err != NK_SUCCESS) {
                  return err;
                }
                if (!is_closed) {
                  set_error_span(parser, group_specifier_begin, comment_head_len);
                  return NK_ERR_UNTERMINATED_GROUP;
                }
                retry = true;
                continue;
              }

              case '=':
                parser->pattern_bytes_cursor += width;
                out_token->type = TK_LOOKAROUND_OPEN;
                out_token->data.assertion.type = NK_ASSERTION_TYPE_POSITIVE_LOOKAHEAD;
                return NK_SUCCESS;
              case '!':
                parser->pattern_bytes_cursor += width;
                out_token->type = TK_LOOKAROUND_OPEN;
                out_token->data.assertion.type = NK_ASSERTION_TYPE_NEGATIVE_LOOKAHEAD;
                return NK_SUCCESS;
              case '>':
                parser->pattern_bytes_cursor += width;
                out_token->type = TK_ATOMIC_OPEN;
                return NK_SUCCESS;
              case '~':
                parser->pattern_bytes_cursor += width;
                out_token->type = TK_ABSENCE_OPEN;
                return NK_SUCCESS;

              case '<':
              {
                const uint8_t* less_than_bytes = parser->pattern_bytes_cursor;
                parser->pattern_bytes_cursor += width;
                if (is_at_end(parser)) {
                  set_error_span_to_current(parser, group_specifier_begin);
                  return NK_ERR_UNTERMINATED_GROUP;
                }

                int8_t lookbehind_width;
                uint32_t lookbehind_code;
                nk_error_t err = peek(parser, &lookbehind_width, &lookbehind_code);
                if (err != NK_SUCCESS) {
                  return err;
                }

                if (lookbehind_code == '=') {
                  parser->pattern_bytes_cursor += lookbehind_width;
                  out_token->type = TK_LOOKAROUND_OPEN;
                  out_token->data.assertion.type = NK_ASSERTION_TYPE_POSITIVE_LOOKBEHIND;
                  return NK_SUCCESS;
                } else if (lookbehind_code == '!') {
                  parser->pattern_bytes_cursor += lookbehind_width;
                  out_token->type = TK_LOOKAROUND_OPEN;
                  out_token->data.assertion.type = NK_ASSERTION_TYPE_NEGATIVE_LOOKBEHIND;
                  return NK_SUCCESS;
                }

                parser->pattern_bytes_cursor = less_than_bytes;
                INK_FALLTHROUGH;
              }

              case '\'':
              {
                parser->pattern_bytes_cursor += width;
                uint32_t name_terminator = code == '\'' ? '\'' : '>';
                return ink_lex_named_group(parser, group_specifier_begin, name_terminator, out_token);
              }

              case '(':
              {
                const uint8_t* condition_bytes = parser->pattern_bytes_cursor;
                parser->pattern_bytes_cursor += width;

                return ink_lex_condition(parser, group_specifier_begin, condition_bytes, out_token);
              }

              default:
                if (code != '-' && code != ':' && !is_ascii_letter(code)) {
                  set_error_span(parser, parser->pattern_bytes_cursor, (size_t)width);
                  return NK_ERR_UNDEFINED_INLINE_FLAG;
                }
                return lex_inline_flags(parser, group_specifier_begin, width, code, out_token);
            }
          }
        }

        out_token->type = TK_GROUP_OPEN;
        return NK_SUCCESS;
      }

      case ')':
      {
        out_token->type = TK_GROUP_CLOSE;
        return NK_SUCCESS;
      }

      case '\\':
      {
        lex_escaped_text_t text;
        nk_error_t err = ink_lex_escaped_token(parser, parser->pattern_bytes_cursor - width, out_token, &text);
        if (err != NK_SUCCESS || text.terminator == 0) {
          return err;
        }
        return ink_lex_reference(parser, text.letter, text.terminator, out_token);
      }
    }

    if (code == ']') {
      report_warning(
        parser,
        NK_WARN_LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS,
        out_token->span_bytes,
        ink_bytes_len(out_token->span_bytes, parser->pattern_bytes_cursor)
      );
    }

    if (code >= 0x80) {
      parser->has_non_ascii_literal = true;
    }
    out_token->type = TK_LITERAL;
    out_token->data.literal.bytes = parser->pattern_bytes_cursor - width;
    out_token->data.literal.bytes_len = (size_t)width;

    return NK_SUCCESS;
  }

  return NK_ERR_PARSER_BUG;  // unreachable
}

// The ASCII characters with a meaning outside a class (`]` for its warning).
static const bool lex_special_ascii[0x80] = {
  ['\\'] = true,
  ['['] = true,
  [']'] = true,
  ['.'] = true,
  ['^'] = true,
  ['$'] = true,
  ['|'] = true,
  ['*'] = true,
  ['+'] = true,
  ['?'] = true,
  ['{'] = true,
  ['('] = true,
  [')'] = true,
};

static inline bool is_extended_mode_special(uint8_t c) {
  return c == ' ' || ('\t' <= c && c <= '\r') || c == '#';
}

nk_error_t ink_lex(ink_parser_t* parser, token_t* out_token) {
  const uint8_t* bytes = parser->pattern_bytes_cursor;
  if (
    bytes < parser->pattern_bytes_end && *bytes < 0x80 && parser->ascii_compatible && !lex_special_ascii[*bytes] &&
    parser->code_escape_brace_bytes == NULL && !(parser->group.extended_mode && is_extended_mode_special(*bytes))
  ) {
    parser->pattern_bytes_cursor = bytes + 1;
    out_token->type = TK_LITERAL;
    out_token->span_bytes = bytes;
    out_token->span_bytes_len = 1;
    out_token->data.literal.bytes = bytes;
    out_token->data.literal.bytes_len = 1;
    return NK_SUCCESS;
  }

  return finish_token(parser, out_token, lex_impl(parser, out_token));
}

bool ink_lex_skip_literals(ink_parser_t* parser) {
  if (!parser->ascii_compatible || parser->code_escape_brace_bytes != NULL) {
    return false;
  }
  const uint8_t* cursor = parser->pattern_bytes_cursor;
  const uint8_t* end = parser->pattern_bytes_end;
  if (parser->group.extended_mode) {
    while (cursor < end && *cursor < 0x80 && !lex_special_ascii[*cursor] && !is_extended_mode_special(*cursor)) {
      cursor++;
    }
  } else {
    while (cursor < end && *cursor < 0x80 && !lex_special_ascii[*cursor]) {
      cursor++;
    }
  }
  bool skipped = cursor != parser->pattern_bytes_cursor;
  parser->pattern_bytes_cursor = cursor;
  return skipped;
}

void ink_lex_join_literals(ink_parser_t* parser, token_t* tok) {
  const uint8_t* bytes = tok->span_bytes;
  if (
    tok->type != TK_LITERAL || tok->span_bytes_len != 1 || parser->pattern_bytes_cursor != bytes + 1 ||
    tok->data.literal.bytes != bytes || tok->data.literal.bytes_len != 1 || !ink_lex_skip_literals(parser)
  ) {
    return;
  }
  const uint8_t* end = parser->pattern_bytes_cursor;
  if (end < parser->pattern_bytes_end && *end != '|' && *end != ')') {
    end--;
    parser->pattern_bytes_cursor = end;
  }
  tok->span_bytes_len = ink_bytes_len(bytes, end);
  tok->data.literal.bytes_len = tok->span_bytes_len;
}
