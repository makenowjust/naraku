#include <naraku/internal/syntax/lex_tokens.h>

// The name of a group, or the target of a reference, given up after an error.
#define EMPTY_NAME_BUF ((ink_pbuf_t){.type = INK_PBUF_VIEW, .cap = 0, .bytes = NULL, .bytes_len = 0})

/**
 * `*out_terminator_bytes` is NULL if the name is not terminated: `)` ends a
 * name.
 */
static nk_error_t find_group_name_terminator(
  ink_parser_t* parser,
  const uint8_t* name_bytes,
  uint32_t terminator,
  const uint8_t** out_terminator_bytes
) {
  *out_terminator_bytes = NULL;
  const uint8_t* cursor = name_bytes;
  while (cursor < parser->pattern_bytes_end) {
    nk_char_t r = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
    if (r.status != NK_CHAR_VALID) {
      set_error_span(parser, cursor, invalid_char_len(parser->scheme, cursor, parser->pattern_bytes_end));
      return NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN;
    }
    if (r.code == terminator) {
      *out_terminator_bytes = cursor;
      return NK_SUCCESS;
    }
    if (r.code == ')') {
      return NK_SUCCESS;
    }
    cursor += r.len;
    if (r.code == '\\' && cursor < parser->pattern_bytes_end) {
      nk_char_t next = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
      if (next.status != NK_CHAR_VALID) {
        set_error_span(parser, cursor, invalid_char_len(parser->scheme, cursor, parser->pattern_bytes_end));
        return NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN;
      }
      cursor += next.len;
    }
  }
  return NK_SUCCESS;
}

static nk_error_t invalid_group_name(
  ink_parser_t* parser,
  const uint8_t* opening_bytes,
  const uint8_t* name_bytes,
  uint32_t terminator,
  nk_error_t unterminated_error
) {
  const uint8_t* terminator_bytes;
  nk_error_t err = find_group_name_terminator(parser, name_bytes, terminator, &terminator_bytes);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (terminator_bytes != NULL) {
    set_error_span(parser, name_bytes, ink_bytes_len(name_bytes, terminator_bytes));
    return NK_ERR_INVALID_GROUP_NAME;
  }
  set_error_span(parser, opening_bytes, ink_bytes_len(opening_bytes, name_bytes));
  return unterminated_error;
}

static const uint8_t* find_condition_close(ink_parser_t* parser, const uint8_t* cursor) {
  while (cursor < parser->pattern_bytes_end) {
    nk_char_t r = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
    if (r.status != NK_CHAR_VALID) {
      return NULL;
    }
    if (r.code == ')') {
      return cursor;
    }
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

static bool is_recoverable_group_name_error(nk_error_t err) {
  switch (err) {
    case NK_ERR_EMPTY_GROUP_NAME:
    case NK_ERR_INVALID_GROUP_NAME:
    case NK_ERR_INVALID_GROUP_NUMBER:
    case NK_ERR_TOO_LARGE_CAPTURE_NUMBER:
    case NK_ERR_TOO_LARGE_CAPTURE_DEPTH:
    case NK_ERR_UNDEFINED_GROUP:
      return true;
    default:
      return false;
  }
}

/**
 * When `)` closes the condition, the condition is skipped up to `)`, and the
 * group is made without the target of the condition.
 */
static nk_error_t recover_from_condition_error(
  ink_parser_t* parser,
  nk_error_t err,
  const uint8_t* condition_bytes,
  bool* out_is_recovered
) {
  *out_is_recovered = false;
  if (!parser->recovers_errors || (err != NK_ERR_INVALID_CONDITION && !is_recoverable_group_name_error(err))) {
    return err;
  }
  nk_char_t open =
    nk_scheme_next(parser->scheme, condition_bytes, (size_t)(parser->pattern_bytes_end - condition_bytes));
  const uint8_t* close_bytes =
    open.status == NK_CHAR_VALID ? find_condition_close(parser, condition_bytes + open.len) : NULL;
  if (close_bytes == NULL) {
    return err;
  }
  err = recover_from_error(parser, err);
  if (err != NK_SUCCESS) {
    return err;
  }
  parser->pattern_bytes_cursor = close_bytes;
  *out_is_recovered = true;
  return NK_SUCCESS;
}

/**
 * When the name is terminated, the name and the terminator are skipped, and
 * the token is made without its target.
 */
static nk_error_t recover_from_group_name_error(
  ink_parser_t* parser,
  nk_error_t err,
  const uint8_t* name_bytes,
  uint32_t terminator,
  bool* out_is_recovered
) {
  *out_is_recovered = false;
  if (!parser->recovers_errors || !is_recoverable_group_name_error(err)) {
    return err;
  }

  const uint8_t* error_bytes = parser->error_bytes;
  size_t error_bytes_len = parser->error_bytes_len;
  const uint8_t* terminator_bytes;
  nk_error_t find_err = find_group_name_terminator(parser, name_bytes, terminator, &terminator_bytes);
  parser->error_bytes = error_bytes;
  parser->error_bytes_len = error_bytes_len;
  if (find_err != NK_SUCCESS || terminator_bytes == NULL) {
    return err;
  }

  err = recover_from_error(parser, err);
  if (err != NK_SUCCESS) {
    return err;
  }
  int8_t width;
  uint32_t code;
  parser->pattern_bytes_cursor = terminator_bytes;
  err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  parser->pattern_bytes_cursor += width;
  *out_is_recovered = true;
  return NK_SUCCESS;
}

static nk_error_t lex_group_name_terminator(
  ink_parser_t* parser,
  const uint8_t* opening_bytes,
  const uint8_t* name_bytes,
  uint32_t terminator
) {
  if (is_at_end(parser)) {
    set_error_span(parser, opening_bytes, ink_bytes_len(opening_bytes, name_bytes));
    return NK_ERR_UNTERMINATED_GROUP_NAME;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (code != terminator) {
    return invalid_group_name(parser, opening_bytes, name_bytes, terminator, NK_ERR_UNTERMINATED_GROUP_NAME);
  }

  parser->pattern_bytes_cursor += width;
  return NK_SUCCESS;
}

static nk_error_t lex_capture_num_or_name(
  ink_parser_t* parser,
  const uint8_t* opening_bytes,
  uint32_t terminator,
  const uint8_t* limit,
  uint32_t* out_num,
  bool* out_has_name,
  ink_pbuf_t* out_name_buf,
  nk_error_t unterminated_error
) {
  *out_has_name = true;
  const uint8_t* name_bytes = parser->pattern_bytes_cursor;

  if (is_at_end(parser)) {
    set_error_span(parser, opening_bytes, ink_bytes_len(opening_bytes, name_bytes));
    return unterminated_error;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  int32_t sign = 1;
  bool is_forward_relative = false;
  const uint8_t* num_begin = parser->pattern_bytes_cursor;
  if (is_decimal_digit(code)) {
    *out_has_name = false;
  } else if (code == '-') {
    if (out_num == NULL) {
      return invalid_group_name(parser, opening_bytes, name_bytes, terminator, unterminated_error);
    }
    sign = -1;
    parser->pattern_bytes_cursor += width;

    if (is_at_end(parser)) {
      set_error_span(parser, opening_bytes, ink_bytes_len(opening_bytes, name_bytes));
      return unterminated_error;
    }

    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (!is_decimal_digit(code)) {
      return invalid_group_name(parser, opening_bytes, name_bytes, terminator, unterminated_error);
    }

    *out_has_name = false;
  } else if (code == '+') {
    // `+` followed by a non-digit begins a name.
    parser->pattern_bytes_cursor += width;

    int8_t next_width = 0;
    uint32_t next_code = 0;
    if (!is_at_end(parser)) {
      err = peek(parser, &next_width, &next_code);
      if (err != NK_SUCCESS) {
        return err;
      }
    }

    if (!is_at_end(parser) && is_decimal_digit(next_code)) {
      *out_has_name = false;
      is_forward_relative = true;
    } else {
      parser->pattern_bytes_cursor = num_begin;
    }
  }

  if (*out_has_name) {
    nk_error_t err = ink_lex_name(parser, terminator, limit, true, out_name_buf, unterminated_error);
    if (err != NK_SUCCESS) {
      if (err == unterminated_error) {
        set_error_span(parser, opening_bytes, ink_bytes_len(opening_bytes, name_bytes));
      }
      return err;
    }

    if (out_name_buf->bytes_len == 0) {
      err = peek(parser, &width, &code);
      if (err != NK_SUCCESS) {
        return err;
      }
      set_error_span(parser, opening_bytes, ink_bytes_len(opening_bytes, parser->pattern_bytes_cursor + width));
      return NK_ERR_EMPTY_GROUP_NAME;
    }

    return NK_SUCCESS;
  }

  if (out_num == NULL) {
    return invalid_group_name(parser, opening_bytes, name_bytes, terminator, unterminated_error);
  }
  uint32_t num;
  err = ink_lex_decimal_number(parser, &num, INK_MAX_CAPTURE_NUM, NK_ERR_TOO_LARGE_CAPTURE_NUMBER);
  if (err != NK_SUCCESS) {
    return err;
  }

  if ((is_forward_relative || sign < 0) && num == 0) {
    set_error_span_to_current(parser, num_begin);
    return NK_ERR_INVALID_GROUP_NUMBER;
  }

  if (is_forward_relative) {
    // Whether the group exists is checked when the references are resolved.
    if ((uint64_t)parser->num_capture_groups + num > INK_MAX_CAPTURE_NUM) {
      set_error_span_to_current(parser, num_begin);
      return NK_ERR_TOO_LARGE_CAPTURE_NUMBER;
    }
    *out_num = parser->num_capture_groups + num;
    return NK_SUCCESS;
  }

  int32_t num_or_relative_num = sign * (int32_t)num;
  if (num_or_relative_num >= 0) {
    *out_num = (uint32_t)num_or_relative_num;
  } else {
    if ((int64_t)parser->num_capture_groups + 1 + num_or_relative_num <= 0) {
      set_error_span_to_current(parser, num_begin);
      return NK_ERR_UNDEFINED_GROUP;
    }

    *out_num = (uint32_t)((int32_t)parser->num_capture_groups + 1 + num_or_relative_num);
  }

  return NK_SUCCESS;
}

/**
 * A sign is a depth only when it is not escaped, is followed only by digits up
 * to the terminator, and is not at the beginning (`\k<-1>` is a relative
 * number).
 */
static const uint8_t* find_depth_suffix(ink_parser_t* parser, uint32_t terminator) {
  const uint8_t* begin = ink_lex_skip_line_continuations(parser, parser->pattern_bytes_cursor);
  const uint8_t* cursor = begin;
  const uint8_t* sign_bytes = NULL;
  bool has_digits_after_sign = false;

  while (cursor < parser->pattern_bytes_end) {
    nk_char_t r = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
    if (r.status != NK_CHAR_VALID) {
      return NULL;
    }

    if (r.code == terminator) {
      return sign_bytes != NULL && has_digits_after_sign && sign_bytes != begin ? sign_bytes : NULL;
    }
    if (r.code == ')') {
      return NULL;
    }

    if (r.code == '\\') {
      const uint8_t* continuations_end = ink_lex_skip_line_continuations(parser, cursor);
      if (continuations_end != cursor) {
        cursor = continuations_end;
        continue;
      }
      cursor += r.len;
      if (cursor < parser->pattern_bytes_end) {
        nk_char_t next = nk_scheme_next(parser->scheme, cursor, (size_t)(parser->pattern_bytes_end - cursor));
        if (next.status != NK_CHAR_VALID) {
          return NULL;
        }
        cursor += next.len;
      }
      sign_bytes = NULL;
      continue;
    }

    if (r.code == '+' || r.code == '-') {
      sign_bytes = cursor;
      has_digits_after_sign = false;
    } else if (is_decimal_digit(r.code)) {
      has_digits_after_sign = true;
    } else {
      sign_bytes = NULL;
    }
    cursor += r.len;
  }

  return NULL;
}

typedef struct {
  uint32_t capture_num;
  bool has_name;
  ink_pbuf_t name_buf;
  bool has_depth;
  int32_t depth;
} reference_t;

static nk_error_t lex_reference_target(
  ink_parser_t* parser,
  const uint8_t* opening_bytes,
  uint32_t terminator,
  bool allow_depth,
  reference_t* ref,
  nk_error_t unterminated_error
) {
  ref->has_depth = false;

  // Any other `+` or `-` is a part of the name.
  const uint8_t* depth_begin = allow_depth ? find_depth_suffix(parser, terminator) : NULL;

  nk_error_t err = lex_capture_num_or_name(
    parser,
    opening_bytes,
    terminator,
    depth_begin,
    &ref->capture_num,
    &ref->has_name,
    &ref->name_buf,
    unterminated_error
  );
  if (err != NK_SUCCESS) {
    return err;
  }

  if (depth_begin == NULL || parser->pattern_bytes_cursor != depth_begin) {
    return NK_SUCCESS;
  }

  int8_t width;
  uint32_t code;
  err = consume(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  bool is_negative = code == '-';

  // The level has no bound but its type, `int32_t`.
  uint32_t depth;
  uint32_t max_depth = is_negative ? (uint32_t)INT32_MAX + 1u : (uint32_t)INT32_MAX;
  err = ink_lex_decimal_number(parser, &depth, max_depth, NK_ERR_TOO_LARGE_CAPTURE_DEPTH);
  if (err != NK_SUCCESS) {
    return err;
  }

  ref->has_depth = true;
  if (!is_negative) {
    ref->depth = (int32_t)depth;
  } else if (depth > (uint32_t)INT32_MAX) {
    ref->depth = INT32_MIN;
  } else {
    ref->depth = -(int32_t)depth;
  }
  return NK_SUCCESS;
}

nk_error_t ink_lex_named_group(
  ink_parser_t* parser,
  const uint8_t* group_specifier_begin,
  uint32_t name_terminator,
  token_t* out_token
) {
  const uint8_t* group_name_begin = parser->pattern_bytes_cursor;

  bool has_name;
  ink_pbuf_t name_buf = EMPTY_NAME_BUF;
  nk_error_t err = lex_capture_num_or_name(
    parser,
    group_specifier_begin,
    name_terminator,
    NULL,
    NULL,
    &has_name,
    &name_buf,
    NK_ERR_UNTERMINATED_GROUP_NAME
  );

  size_t group_name_len = ink_bytes_len(group_name_begin, parser->pattern_bytes_cursor);
  if (err == NK_SUCCESS) {
    err = lex_group_name_terminator(parser, group_specifier_begin, group_name_begin, name_terminator);
  }
  bool is_recovered;
  err = recover_from_group_name_error(parser, err, group_name_begin, name_terminator, &is_recovered);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (is_recovered) {
    name_buf = EMPTY_NAME_BUF;
    group_name_len = 0;
  }

  out_token->type = TK_NAMED_GROUP_OPEN;
  out_token->data.named_group.name_buf = name_buf;
  out_token->data.named_group.name_bytes = group_name_begin;
  out_token->data.named_group.name_bytes_len = group_name_len;

  return NK_SUCCESS;
}

static nk_error_t finish_reference(
  ink_parser_t* parser,
  const uint8_t* name_bytes,
  size_t name_bytes_len,
  const reference_t* ref,
  bool is_recovered,
  token_t* out_token
) {
  // The group 0 is the whole pattern, not a group to refer back to.
  if (!is_recovered && !ref->has_name && ref->capture_num == 0) {
    set_error_span(parser, name_bytes, name_bytes_len);
    nk_error_t err = recover_from_error(parser, NK_ERR_INVALID_GROUP_NUMBER);
    if (err != NK_SUCCESS) {
      return err;
    }
    is_recovered = true;
  }

  if (is_recovered || ref->has_name) {
    out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_NAME;
    out_token->data.back_ref.name_buf = is_recovered ? EMPTY_NAME_BUF : ref->name_buf;
    out_token->data.back_ref.capture_num = 0;
  } else {
    out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_CAPTURE_NUM;
    out_token->data.back_ref.capture_num = ref->capture_num;
  }
  out_token->data.back_ref.has_depth = !is_recovered && ref->has_depth;
  out_token->data.back_ref.depth = out_token->data.back_ref.has_depth ? ref->depth : 0;

  return NK_SUCCESS;
}

nk_error_t ink_lex_condition(
  ink_parser_t* parser,
  const uint8_t* group_specifier_begin,
  const uint8_t* condition_bytes,
  token_t* out_token
) {
  if (is_at_end(parser)) {
    set_error_span_to_current(parser, group_specifier_begin);
    return NK_ERR_UNTERMINATED_GROUP;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  const uint8_t* name_bytes = parser->pattern_bytes_cursor;
  size_t name_bytes_len = 0;

  reference_t ref = {0};

  bool is_recovered = false;
  if (is_decimal_digit(code) || code == '-' || code == '+') {
    err = lex_reference_target(parser, group_specifier_begin, ')', true, &ref, NK_ERR_UNTERMINATED_GROUP);
    name_bytes_len = ink_bytes_len(name_bytes, parser->pattern_bytes_cursor);
  } else if (code == '\'' || code == '<') {
    parser->pattern_bytes_cursor += width;
    name_bytes = parser->pattern_bytes_cursor;

    uint32_t name_terminator = code == '\'' ? '\'' : '>';
    err =
      lex_reference_target(parser, group_specifier_begin, name_terminator, true, &ref, NK_ERR_UNTERMINATED_GROUP_NAME);
    name_bytes_len = ink_bytes_len(name_bytes, parser->pattern_bytes_cursor);
    if (err == NK_SUCCESS) {
      err = lex_group_name_terminator(parser, group_specifier_begin, name_bytes, name_terminator);
    }
  } else {
    set_error_span(parser, condition_bytes, ink_bytes_len(condition_bytes, parser->pattern_bytes_cursor + width));
    err = NK_ERR_INVALID_CONDITION;
  }
  err = recover_from_condition_error(parser, err, condition_bytes, &is_recovered);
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

  if (code != ')') {
    set_error_span(parser, condition_bytes, ink_bytes_len(condition_bytes, parser->pattern_bytes_cursor + width));
    err = recover_from_condition_error(parser, NK_ERR_INVALID_CONDITION, condition_bytes, &is_recovered);
    if (err != NK_SUCCESS) {
      return err;
    }
    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  err = finish_reference(parser, name_bytes, name_bytes_len, &ref, is_recovered, out_token);
  if (err != NK_SUCCESS) {
    return err;
  }
  parser->pattern_bytes_cursor += width;
  out_token->type = TK_CONDITIONAL_OPEN;
  return NK_SUCCESS;
}

nk_error_t ink_lex_reference(ink_parser_t* parser, uint32_t letter, uint32_t name_terminator, token_t* out_token) {
  const uint8_t* name_bytes = parser->pattern_bytes_cursor;
  reference_t ref = {0};
  bool is_back_ref = letter == 'k';
  nk_error_t err = lex_reference_target(
    parser,
    out_token->span_bytes,
    name_terminator,
    is_back_ref,
    &ref,
    NK_ERR_UNTERMINATED_GROUP_NAME
  );
  size_t name_bytes_len = ink_bytes_len(name_bytes, parser->pattern_bytes_cursor);
  if (err == NK_SUCCESS) {
    err = lex_group_name_terminator(parser, out_token->span_bytes, name_bytes, name_terminator);
  }
  bool is_recovered;
  err = recover_from_group_name_error(parser, err, name_bytes, name_terminator, &is_recovered);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (is_back_ref) {
    out_token->type = TK_BACK_REF;
    return finish_reference(parser, name_bytes, name_bytes_len, &ref, is_recovered, out_token);
  }

  out_token->type = TK_CALL;
  if (is_recovered || ref.has_name) {
    out_token->data.call.target_kind = NK_CALL_TARGET_KIND_NAME;
    out_token->data.call.capture_num = 0;
    out_token->data.call.name_buf = is_recovered ? EMPTY_NAME_BUF : ref.name_buf;
  } else if (ref.capture_num == 0) {
    out_token->data.call.target_kind = NK_CALL_TARGET_KIND_ROOT;
    out_token->data.call.capture_num = 0;
  } else {
    out_token->data.call.target_kind = NK_CALL_TARGET_KIND_CAPTURE_NUM;
    out_token->data.call.capture_num = ref.capture_num;
  }

  return NK_SUCCESS;
}
