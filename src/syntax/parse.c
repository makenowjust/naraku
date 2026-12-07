#include <naraku/syntax.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/lex.h>
#include <naraku/internal/syntax.h>

#include <string.h>  // for memcpy, memcmp, strlen
#include <stdint.h>  // for SIZE_MAX

nk_error_t nk_parser_init(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  nk_parser_t* out_parser
) {
  return ink_parser_init(pattern_bytes, pattern_bytes_end, enc, enc->scheme, options, out_parser);
}

// ==========================================================================
//
// Parser implementation:
//
// ==========================================================================

static inline size_t span_offset_from_bytes(nk_parser_t* parser, const uint8_t* span_bytes) {
  return (size_t)(span_bytes - parser->pattern_bytes_begin);
}

static inline size_t span_length_from_bytes(const uint8_t* span_bytes, const uint8_t* span_bytes_end) {
  return (size_t)(span_bytes_end - span_bytes);
}

/**
 * Makes room for one more element in the array `*elems` of `len` elements of
 * `elem_size` bytes and capacity `*cap`, allocated from the arena.
 */
static nk_error_t arena_array_reserve(nk_parser_t* parser, void** elems, size_t len, size_t* cap, size_t elem_size) {
  if (len < *cap) {
    return NK_SUCCESS;
  }

  size_t new_cap = *cap == 0 ? 4 : *cap * 2;
  if (new_cap > SIZE_MAX / elem_size) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_error_t err = ink_arena_grow(&parser->arena, elems, *cap * elem_size, new_cap * elem_size);
  if (err != NK_SUCCESS) {
    return err;
  }
  *cap = new_cap;
  return NK_SUCCESS;
}

/**
 * Enters a group or a character class (the caller sets the span of the error
 * to its opening): the depth of parsing is their nesting, as the recursion of
 * the parser in one of them is bounded.
 */
static inline nk_error_t enter_parse_depth(nk_parser_t* parser) {
  if (parser->parse_depth >= parser->limits.max_parse_depth) {
    return NK_ERR_PARSE_DEPTH_LIMIT_EXCEEDED;
  }
  if (ink_stack_exhausted(parser)) {
    return NK_ERR_STACK_LIMIT_EXCEEDED;
  }
  parser->parse_depth++;
  return NK_SUCCESS;
}

static inline void leave_parse_depth(nk_parser_t* parser) {
  parser->parse_depth--;
}

static nk_error_t parse_char_class_item(nk_parser_t* parser, token_t* tok, nk_class_expr_t** out_expr_ptr);
static nk_error_t parse_char_class_operand(nk_parser_t* parser, token_t* tok, nk_class_expr_t** out_expr_ptr);
static nk_error_t
parse_char_class_body(nk_parser_t* parser, const uint8_t* char_class_open_span_bytes, nk_class_expr_t** out_expr_ptr);

static nk_error_t alloc_class_expr(
  nk_parser_t* parser,
  nk_class_expr_type_t type,
  const uint8_t* span_bytes,
  const uint8_t* span_bytes_end,
  nk_class_expr_t** out_expr_ptr
) {
  nk_class_expr_t* expr = NULL;
  nk_error_t err = ink_arena_alloc(&parser->arena, sizeof(nk_class_expr_t), (void**)&expr);
  if (err != NK_SUCCESS) {
    return err;
  }
  expr->type = type;
  expr->span_offset = span_offset_from_bytes(parser, span_bytes);
  expr->span_length = span_length_from_bytes(span_bytes, span_bytes_end);
  *out_expr_ptr = expr;
  return NK_SUCCESS;
}

static inline const uint8_t* class_expr_span_bytes(nk_parser_t* parser, const nk_class_expr_t* expr) {
  return parser->pattern_bytes_begin + expr->span_offset;
}

static inline const uint8_t* class_expr_span_end_bytes(nk_parser_t* parser, const nk_class_expr_t* expr) {
  return parser->pattern_bytes_begin + expr->span_offset + expr->span_length;
}

static inline bool is_char_class_operator(token_type_t type) {
  return type == TK_CHAR_CLASS_INTERSECTION || type == TK_CHAR_CLASS_DIFFERENCE ||
         type == TK_CHAR_CLASS_SYMMETRIC_DIFFERENCE;
}

// Whether `tok` ends an operand (the items written in a row).
static inline bool ends_char_class_operand(const token_t* tok) {
  return tok->type == TK_CHAR_CLASS_CLOSE || tok->type == TK_END || is_char_class_operator(tok->type);
}

// Whether the token can be an end of a range (a character, not a nested class
// or a set such as `\w`).
static inline bool is_char_class_range_end_token(token_type_t type) {
  return type == TK_CODE || type == TK_CHAR_CLASS_LITERAL_CODE || type == TK_CHAR_CLASS_LITERAL_HYPHEN ||
         type == TK_CHAR_NAME;
}

// Whether the item `item`, whose first token is of `first_tok_type`, can be an
// end of a range: a character, not a string (e.g., `\u{61 62}` under
// `(*string_escapes)`). A named character sequence is decided after parsing.
static inline bool is_char_class_range_end(token_type_t first_tok_type, const nk_class_expr_t* item) {
  return is_char_class_range_end_token(first_tok_type) && item->type != NK_CLASS_EXPR_STRING;
}

static inline nk_char_name_ref_t char_name_ref_from_token(nk_parser_t* parser, const token_t* tok) {
  return (nk_char_name_ref_t){
    .name_buf = tok->data.char_name.name_buf,
    .name_offset = span_offset_from_bytes(parser, tok->data.char_name.name_bytes),
    .name_length = span_length_from_bytes(tok->data.char_name.name_bytes, tok->data.char_name.name_bytes_end),
  };
}

// Whether more codes of the braces of the code of `tok` (`\u{...}` or
// `\x{...}`) follow, which are one string with it under `(*string_escapes)`.
static inline bool has_more_codes_of_string(const nk_parser_t* parser, const token_t* tok) {
  return tok->type == TK_CODE && parser->string_escapes && parser->code_escape_brace_bytes != NULL;
}

// The name of an end of a range (`NULL` for a code), copied out of the item,
// whose data becomes the range.
static nk_error_t
range_end_name(nk_parser_t* parser, const nk_class_expr_t* item, const nk_char_name_ref_t** out_name) {
  *out_name = NULL;
  if (item->type != NK_CLASS_EXPR_CHAR_NAME) {
    return NK_SUCCESS;
  }
  void* name = NULL;
  nk_error_t err = ink_arena_dup(&parser->arena, &item->data.char_name, sizeof(nk_char_name_ref_t), &name);
  if (err != NK_SUCCESS) {
    return err;
  }
  *out_name = (const nk_char_name_ref_t*)name;
  return NK_SUCCESS;
}

// Makes an expression of `children` (`children_len >= 1`) joined by `type`:
// the child itself if it is alone.
static nk_error_t make_class_nary_expr(
  nk_parser_t* parser,
  nk_class_expr_type_t type,
  nk_class_expr_t** children,
  size_t children_len,
  nk_class_expr_t** out_expr_ptr
) {
  if (children_len == 1) {
    *out_expr_ptr = children[0];
    return NK_SUCCESS;
  }

  nk_class_expr_t* expr = NULL;
  nk_error_t err = alloc_class_expr(
    parser,
    type,
    class_expr_span_bytes(parser, children[0]),
    class_expr_span_end_bytes(parser, children[children_len - 1]),
    &expr
  );
  if (err != NK_SUCCESS) {
    return err;
  }
  expr->data.nary.children_len = children_len;
  expr->data.nary.children = children;
  *out_expr_ptr = expr;
  return NK_SUCCESS;
}

// The pieces of a string in a class (`NK_CLASS_EXPR_CODE` and
// `NK_CLASS_EXPR_CHAR_NAME` leaves), in an array of the arena.
typedef struct {
  nk_class_expr_t** pieces;
  size_t len;
  size_t cap;
} class_pieces_t;

static nk_error_t append_class_piece(nk_parser_t* parser, class_pieces_t* pieces, nk_class_expr_t* piece) {
  nk_error_t err =
    arena_array_reserve(parser, (void**)&pieces->pieces, pieces->len, &pieces->cap, sizeof(nk_class_expr_t*));
  if (err != NK_SUCCESS) {
    return err;
  }
  pieces->pieces[pieces->len++] = piece;
  return NK_SUCCESS;
}

// A leaf of the character of `tok` (`TK_CODE`, `TK_CHAR_CLASS_LITERAL_CODE`,
// `TK_CHAR_CLASS_LITERAL_HYPHEN` or `TK_CHAR_NAME`), spanning it.
static nk_error_t parse_char_class_char(nk_parser_t* parser, const token_t* tok, nk_class_expr_t** out_expr_ptr) {
  if (tok->type == TK_CODE) {
    nk_error_t err = ink_encode_code_check(parser->scheme, tok->data.code.value);
    if (err != NK_SUCCESS) {
      set_error_span(parser, tok->data.code.code_bytes, tok->data.code.code_bytes_end);
      return err;
    }
  }

  nk_class_expr_t* expr = NULL;
  nk_error_t err = alloc_class_expr(parser, NK_CLASS_EXPR_CODE, tok->span_bytes, tok->span_bytes_end, &expr);
  if (err != NK_SUCCESS) {
    return err;
  }
  switch (tok->type) {
    case TK_CODE:
    case TK_CHAR_CLASS_LITERAL_CODE:
      expr->data.code.code = tok->data.code.value;
      break;
    case TK_CHAR_CLASS_LITERAL_HYPHEN:
      expr->data.code.code = '-';
      break;
    case TK_CHAR_NAME:
      expr->type = NK_CLASS_EXPR_CHAR_NAME;
      expr->data.char_name = char_name_ref_from_token(parser, tok);
      break;
    default:
      return NK_ERR_PARSER_BUG;
  }
  *out_expr_ptr = expr;
  return NK_SUCCESS;
}

// Appends to `pieces` a leaf of the character of `tok`, and the codes after
// it of one string (`has_more_codes_of_string`), each a leaf spanning its
// token: `tok` is left at the token of the last one.
static nk_error_t append_class_pieces(nk_parser_t* parser, token_t* tok, class_pieces_t* pieces) {
  while (true) {
    nk_class_expr_t* piece = NULL;
    nk_error_t err = parse_char_class_char(parser, tok, &piece);
    if (err == NK_SUCCESS) {
      err = append_class_piece(parser, pieces, piece);
    }
    if (err != NK_SUCCESS || !has_more_codes_of_string(parser, tok)) {
      return err;
    }
    err = ink_lex_code_in_brace(parser, tok);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
}

// Makes a string of `pieces` spanning `span_bytes` to `span_bytes_end`: the
// piece itself if it is alone (a character), a `NK_CLASS_EXPR_STRING` of them
// otherwise (of none, the empty string).
static nk_error_t make_class_string(
  nk_parser_t* parser,
  const class_pieces_t* pieces,
  const uint8_t* span_bytes,
  const uint8_t* span_bytes_end,
  nk_class_expr_t** out_expr_ptr
) {
  if (pieces->len == 1) {
    *out_expr_ptr = pieces->pieces[0];
    return NK_SUCCESS;
  }
  nk_error_t err = alloc_class_expr(parser, NK_CLASS_EXPR_STRING, span_bytes, span_bytes_end, out_expr_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  (*out_expr_ptr)->data.nary.children_len = pieces->len;
  (*out_expr_ptr)->data.nary.children = pieces->pieces;
  return NK_SUCCESS;
}

// Parses a string disjunction after `\q{` (`open_tok`) through `}`: the union
// of its alternatives, each a string of its characters (a character if it has
// one), spanning `\q{...}`; an alternative alone is itself, with the span
// widened to `\q{...}`.
static nk_error_t
parse_string_disjunction(nk_parser_t* parser, const token_t* open_tok, nk_class_expr_t** out_expr_ptr) {
  class_pieces_t alternatives = {NULL, 0, 0};
  class_pieces_t pieces = {NULL, 0, 0};

  token_t tok;
  do {
    nk_error_t err = ink_lex_in_string_disjunction(parser, &tok);
    if (err != NK_SUCCESS) {
      return err;
    }

    switch (tok.type) {
      case TK_END:
        set_error_span(parser, open_tok->span_bytes, open_tok->span_bytes_end);  // `\q{`
        return NK_ERR_UNTERMINATED_STRING_DISJUNCTION;
      case TK_CHAR_TYPE:
      case TK_CHAR_PROP:
      case TK_STRING_DISJUNCTION_OPEN:
        set_error_span(parser, tok.span_bytes, tok.span_bytes_end);
        return NK_ERR_SET_IN_STRING_DISJUNCTION;
      case TK_CODE:
      case TK_CHAR_CLASS_LITERAL_CODE:
      case TK_CHAR_NAME:
        err = append_class_pieces(parser, &tok, &pieces);
        break;
      case TK_STRING_DISJUNCTION_ALT:
      case TK_STRING_DISJUNCTION_CLOSE:
      {
        // The end of an alternative: an empty one spans nothing at its end.
        const uint8_t* span_bytes = pieces.len == 0 ? tok.span_bytes : class_expr_span_bytes(parser, pieces.pieces[0]);
        const uint8_t* span_bytes_end =
          pieces.len == 0 ? tok.span_bytes : class_expr_span_end_bytes(parser, pieces.pieces[pieces.len - 1]);
        nk_class_expr_t* alternative = NULL;
        err = make_class_string(parser, &pieces, span_bytes, span_bytes_end, &alternative);
        if (err == NK_SUCCESS) {
          err = append_class_piece(parser, &alternatives, alternative);
        }
        pieces = (class_pieces_t){NULL, 0, 0};
        break;
      }
      default:
        return NK_ERR_PARSER_BUG;
    }
    if (err != NK_SUCCESS) {
      return err;
    }
  } while (tok.type != TK_STRING_DISJUNCTION_CLOSE);

  nk_class_expr_t* expr = NULL;
  nk_error_t err = make_class_nary_expr(parser, NK_CLASS_EXPR_UNION, alternatives.pieces, alternatives.len, &expr);
  if (err != NK_SUCCESS) {
    return err;
  }
  expr->span_offset = span_offset_from_bytes(parser, open_tok->span_bytes);
  expr->span_length = span_length_from_bytes(open_tok->span_bytes, parser->pattern_bytes);
  *out_expr_ptr = expr;
  return NK_SUCCESS;
}

static nk_error_t parse_char_class_item(nk_parser_t* parser, token_t* tok, nk_class_expr_t** out_expr_ptr) {
  *out_expr_ptr = NULL;

  if (tok->type == TK_CHAR_CLASS_OPEN) {
    // A nested class: the expression of its contents, spanning the brackets.
    nk_class_expr_t* expr = NULL;
    nk_error_t err = parse_char_class_body(parser, tok->span_bytes, &expr);
    if (err != NK_SUCCESS) {
      return err;
    }
    expr->span_offset = span_offset_from_bytes(parser, tok->span_bytes);
    expr->span_length = span_length_from_bytes(tok->span_bytes, parser->pattern_bytes);
    *out_expr_ptr = expr;
    return NK_SUCCESS;
  }

  if (tok->type == TK_STRING_DISJUNCTION_OPEN) {
    return parse_string_disjunction(parser, tok, out_expr_ptr);
  }

  if (is_char_class_range_end_token(tok->type)) {
    // A character; under `(*string_escapes)`, the codes of one `\u{...}` or
    // `\x{...}` are one string (e.g., `\u{61 62}`).
    nk_class_expr_t* expr = NULL;
    nk_error_t err = parse_char_class_char(parser, tok, &expr);
    if (err != NK_SUCCESS || !has_more_codes_of_string(parser, tok)) {
      *out_expr_ptr = expr;
      return err;
    }
    const uint8_t* span_bytes = tok->span_bytes;
    class_pieces_t pieces = {NULL, 0, 0};
    err = append_class_piece(parser, &pieces, expr);
    if (err == NK_SUCCESS) {
      err = ink_lex_code_in_brace(parser, tok);
    }
    if (err == NK_SUCCESS) {
      err = append_class_pieces(parser, tok, &pieces);
    }
    if (err != NK_SUCCESS) {
      return err;
    }
    return make_class_string(parser, &pieces, span_bytes, tok->span_bytes_end, out_expr_ptr);
  }

  nk_class_expr_t* expr = NULL;
  nk_error_t err = alloc_class_expr(parser, NK_CLASS_EXPR_CODE, tok->span_bytes, tok->span_bytes_end, &expr);
  if (err != NK_SUCCESS) {
    return err;
  }

  switch (tok->type) {
    case TK_CHAR_TYPE:
      expr->type = NK_CLASS_EXPR_CHAR_TYPE;
      expr->data.char_type.char_type = tok->data.char_type.type;
      expr->data.char_type.is_positive = tok->data.char_type.is_positive;
      expr->data.char_type.is_ascii_only = parser->char_type_is_ascii_only;
      break;
    case TK_CHAR_PROP:
      expr->type = NK_CLASS_EXPR_CHAR_PROP;
      expr->data.char_prop.is_positive = tok->data.char_prop.is_positive;
      expr->data.char_prop.name_buf = tok->data.char_prop.name_buf;
      expr->data.char_prop.name_offset = span_offset_from_bytes(parser, tok->data.char_prop.name_bytes);
      expr->data.char_prop.name_length =
        span_length_from_bytes(tok->data.char_prop.name_bytes, tok->data.char_prop.name_bytes_end);
      break;
    case TK_POSIX_CHAR_CLASS:
      expr->type = NK_CLASS_EXPR_POSIX_CLASS;
      expr->data.posix_class.posix_class = tok->data.posix_char_class.char_class;
      expr->data.posix_class.is_positive = tok->data.posix_char_class.is_positive;
      expr->data.posix_class.is_ascii_only = parser->posix_char_class_is_ascii_only;
      break;
    default:
      return NK_ERR_PARSER_BUG;
  }

  *out_expr_ptr = expr;
  return NK_SUCCESS;
}

// Parses the items written in a row (e.g., `a-z\d[xy]`) up to an operator,
// `]` or the end. `*out_expr_ptr` is `NULL` if there is no item.
static nk_error_t parse_char_class_operand(nk_parser_t* parser, token_t* tok, nk_class_expr_t** out_expr_ptr) {
  *out_expr_ptr = NULL;
  const uint8_t* span_bytes = tok->span_bytes;

  size_t items_len = 0;
  size_t items_cap = 0;
  nk_class_expr_t** items = NULL;

  while (!ends_char_class_operand(tok)) {
    token_t begin_tok = *tok;
    nk_class_expr_t* item = NULL;
    nk_error_t err = parse_char_class_item(parser, tok, &item);
    if (err != NK_SUCCESS) {
      return err;
    }

    err = ink_lex_in_char_class(parser, tok, CC_STATE_HAS_RANGE_BEGIN);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (tok->type == TK_CHAR_CLASS_RANGE_HYPHEN) {
      if (begin_tok.type == TK_CHAR_CLASS_LITERAL_HYPHEN && begin_tok.data.literal_hyphen.is_first) {
        report_warning(
          parser,
          NK_WARN_LITERAL_HYPHEN_AT_BEGINNING_OF_CHAR_CLASS,
          begin_tok.span_bytes,
          begin_tok.span_bytes_end
        );
      }

      err = ink_lex_in_char_class(parser, tok, CC_STATE_WAIT_RANGE_END);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (tok->type == TK_CHAR_CLASS_LITERAL_HYPHEN && tok->data.literal_hyphen.is_last) {
        report_warning(parser, NK_WARN_LITERAL_HYPHEN_AT_END_OF_CHAR_CLASS, tok->span_bytes, tok->span_bytes_end);
      }

      if (!is_char_class_range_end(begin_tok.type, item)) {
        set_error_span(parser, class_expr_span_bytes(parser, item), class_expr_span_end_bytes(parser, item));
        return NK_ERR_INVALID_CHAR_CLASS_RANGE;
      }

      token_type_t end_tok_type = tok->type;
      nk_class_expr_t* end_item = NULL;
      err = parse_char_class_item(parser, tok, &end_item);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (!is_char_class_range_end(end_tok_type, end_item)) {
        set_error_span(parser, class_expr_span_bytes(parser, end_item), class_expr_span_end_bytes(parser, end_item));
        return NK_ERR_INVALID_CHAR_CLASS_RANGE;
      }

      // An end of `\N{...}` keeps its name: what it names, and the order of
      // the ends, are decided after parsing.
      const nk_char_name_ref_t* begin_name = NULL;
      const nk_char_name_ref_t* end_name = NULL;
      err = range_end_name(parser, item, &begin_name);
      if (err == NK_SUCCESS) {
        err = range_end_name(parser, end_item, &end_name);
      }
      if (err != NK_SUCCESS) {
        return err;
      }
      uint32_t begin_code = begin_name == NULL ? item->data.code.code : 0;
      uint32_t end_code = end_name == NULL ? end_item->data.code.code : 0;
      if (begin_name == NULL && end_name == NULL && begin_code > end_code) {
        set_error_span(parser, class_expr_span_bytes(parser, item), class_expr_span_end_bytes(parser, end_item));
        return NK_ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER;
      }

      item->type = NK_CLASS_EXPR_RANGE;
      item->data.range.begin_code = begin_code;
      item->data.range.end_code = end_code;
      item->data.range.begin_name = begin_name;
      item->data.range.end_name = end_name;
      item->span_length = span_length_from_bytes(begin_tok.span_bytes, tok->span_bytes_end);

      err = ink_lex_in_char_class(parser, tok, CC_STATE_WAIT_RANGE_BEGIN);
      if (err != NK_SUCCESS) {
        return err;
      }
    }

    err = arena_array_reserve(parser, (void**)&items, items_len, &items_cap, sizeof(nk_class_expr_t*));
    if (err != NK_SUCCESS) {
      return err;
    }
    items[items_len++] = item;
  }

  if (items_len == 0) {
    return NK_SUCCESS;
  }
  if (items_len == 1) {
    *out_expr_ptr = items[0];
    return NK_SUCCESS;
  }

  nk_class_expr_t* expr = NULL;
  nk_error_t err = alloc_class_expr(parser, NK_CLASS_EXPR_UNION, span_bytes, tok->span_bytes, &expr);
  if (err != NK_SUCCESS) {
    return err;
  }
  expr->data.nary.children_len = items_len;
  expr->data.nary.children = items;
  *out_expr_ptr = expr;
  return NK_SUCCESS;
}

static nk_class_expr_type_t class_expr_type_of_operator(token_type_t type) {
  switch (type) {
    case TK_CHAR_CLASS_DIFFERENCE:
      return NK_CLASS_EXPR_DIFFERENCE;
    case TK_CHAR_CLASS_SYMMETRIC_DIFFERENCE:
      return NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE;
    default:
      return NK_CLASS_EXPR_INTERSECTION;
  }
}

// Parses the contents of a class after `[` (at `char_class_open_span_bytes`)
// through `]`: the operands joined by one operator, negated by `^`.
static nk_error_t parse_char_class_body_impl(
  nk_parser_t* parser,
  const uint8_t* char_class_open_span_bytes,
  nk_class_expr_t** out_expr_ptr
) {
  *out_expr_ptr = NULL;

  token_t tok;
  nk_error_t err = ink_lex_in_char_class(parser, &tok, CC_STATE_BEGIN);
  if (err != NK_SUCCESS) {
    return err;
  }

  bool is_negated = false;
  if (tok.type == TK_CHAR_CLASS_NEGATION) {
    is_negated = true;

    err = ink_lex_in_char_class(parser, &tok, CC_STATE_BEGIN_AFTER_NEGATION);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  if (tok.type == TK_CHAR_CLASS_CLOSE) {
    set_error_span(parser, char_class_open_span_bytes, tok.span_bytes_end);
    return NK_ERR_EMPTY_CHAR_CLASS;
  }

  nk_class_expr_t* operand = NULL;
  err = parse_char_class_operand(parser, &tok, &operand);
  if (err != NK_SUCCESS) {
    return err;
  }

  size_t operands_len = 0;
  size_t operands_cap = 0;
  nk_class_expr_t** operands = NULL;
  token_type_t operator_type = TK_CHAR_CLASS_INTERSECTION;

  while (is_char_class_operator(tok.type)) {
    // Both operands of an operator must not be empty (e.g., `[a&&]`, `[&&a]`).
    if (operand == NULL) {
      set_error_span(parser, tok.span_bytes, tok.span_bytes_end);
      return NK_ERR_EMPTY_CHAR_CLASS_OPERAND;
    }
    // Different operators need brackets (e.g., `[a--b&&c]`).
    if (operands_len > 0 && tok.type != operator_type) {
      set_error_span(parser, tok.span_bytes, tok.span_bytes_end);
      return NK_ERR_MIXED_CHAR_CLASS_OPERATORS;
    }
    operator_type = tok.type;

    err = arena_array_reserve(parser, (void**)&operands, operands_len, &operands_cap, sizeof(nk_class_expr_t*));
    if (err != NK_SUCCESS) {
      return err;
    }
    operands[operands_len++] = operand;

    token_t operator_tok = tok;
    err = ink_lex_in_char_class(parser, &tok, CC_STATE_WAIT_RANGE_BEGIN);
    if (err != NK_SUCCESS) {
      return err;
    }

    err = parse_char_class_operand(parser, &tok, &operand);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (operand == NULL) {
      set_error_span(parser, operator_tok.span_bytes, operator_tok.span_bytes_end);
      return NK_ERR_EMPTY_CHAR_CLASS_OPERAND;
    }
  }

  if (tok.type != TK_CHAR_CLASS_CLOSE) {
    set_error_span_to_char_at(parser, char_class_open_span_bytes);  // `[`
    return NK_ERR_UNTERMINATED_CHAR_CLASS;
  }
  if (operand == NULL) {
    return NK_ERR_PARSER_BUG;
  }

  err = arena_array_reserve(parser, (void**)&operands, operands_len, &operands_cap, sizeof(nk_class_expr_t*));
  if (err != NK_SUCCESS) {
    return err;
  }
  operands[operands_len++] = operand;

  nk_class_expr_t* expr = NULL;
  err = make_class_nary_expr(parser, class_expr_type_of_operator(operator_type), operands, operands_len, &expr);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (is_negated) {
    nk_class_expr_t* complement = NULL;
    err = alloc_class_expr(
      parser,
      NK_CLASS_EXPR_COMPLEMENT,
      char_class_open_span_bytes,
      parser->pattern_bytes,
      &complement
    );
    if (err != NK_SUCCESS) {
      return err;
    }
    complement->data.complement.child = expr;
    expr = complement;
  }

  *out_expr_ptr = expr;
  return NK_SUCCESS;
}

static nk_error_t
parse_char_class_body(nk_parser_t* parser, const uint8_t* char_class_open_span_bytes, nk_class_expr_t** out_expr_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    set_error_span_to_char_at(parser, char_class_open_span_bytes);  // `[`
    return err;
  }

  err = parse_char_class_body_impl(parser, char_class_open_span_bytes, out_expr_ptr);
  leave_parse_depth(parser);
  return err;
}

static inline void set_node_span_from_bytes(
  nk_parser_t* parser,
  nk_node_t* node,
  const uint8_t* span_bytes,
  const uint8_t* span_bytes_end
) {
  node->span_offset = span_offset_from_bytes(parser, span_bytes);
  node->span_length = span_length_from_bytes(span_bytes, span_bytes_end);
}

static inline void set_node_span_from_token(nk_parser_t* parser, nk_node_t* node, const token_t* tok) {
  set_node_span_from_bytes(parser, node, tok->span_bytes, tok->span_bytes_end);
}

static inline const uint8_t* node_span_end_bytes(nk_parser_t* parser, const nk_node_t* node) {
  return parser->pattern_bytes_begin + node->span_offset + node->span_length;
}

static inline const uint8_t* node_span_begin_bytes(nk_parser_t* parser, const nk_node_t* node) {
  return parser->pattern_bytes_begin + node->span_offset;
}

// The size of the struct of a node of `type`. The switch has no `default`, so
// that the compiler warns of a type missing here.
static size_t node_size(nk_node_type_t type) {
  switch (type) {
    case NK_NODE_TYPE_UNKNOWN:
      break;
    case NK_NODE_TYPE_LITERAL:
      return sizeof(nk_literal_node_t);
    case NK_NODE_TYPE_CHAR_CLASS:
      return sizeof(nk_char_class_node_t);
    case NK_NODE_TYPE_CHAR_TYPE:
      return sizeof(nk_char_type_node_t);
    case NK_NODE_TYPE_CHAR_PROP:
      return sizeof(nk_char_prop_node_t);
    case NK_NODE_TYPE_CHAR_NAME:
      return sizeof(nk_char_name_node_t);
    case NK_NODE_TYPE_DOT:
      return sizeof(nk_dot_node_t);
    case NK_NODE_TYPE_NEWLINE:
      return sizeof(nk_newline_node_t);
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
      return sizeof(nk_grapheme_cluster_node_t);
    case NK_NODE_TYPE_KEEP:
      return sizeof(nk_keep_node_t);
    case NK_NODE_TYPE_BACK_REF:
      return sizeof(nk_back_ref_node_t);
    case NK_NODE_TYPE_CALL:
      return sizeof(nk_call_node_t);
    case NK_NODE_TYPE_ASSERTION:
      return sizeof(nk_assertion_node_t);
    case NK_NODE_TYPE_QUANTIFIER:
      return sizeof(nk_quantifier_node_t);
    case NK_NODE_TYPE_CAPTURE:
      return sizeof(nk_capture_node_t);
    case NK_NODE_TYPE_GROUP:
      return sizeof(nk_group_node_t);
    case NK_NODE_TYPE_ATOMIC:
      return sizeof(nk_atomic_node_t);
    case NK_NODE_TYPE_ABSENCE:
      return sizeof(nk_absence_node_t);
    case NK_NODE_TYPE_CONDITIONAL:
      return sizeof(nk_conditional_node_t);
    case NK_NODE_TYPE_CONCAT:
      return sizeof(nk_concat_node_t);
    case NK_NODE_TYPE_ALT:
      return sizeof(nk_alt_node_t);
  }
  return sizeof(nk_node_t);
}

static inline nk_error_t alloc_node(nk_parser_t* parser, nk_node_type_t type, nk_node_t** out_node_ptr) {
  nk_node_t* node = NULL;
  nk_error_t err = ink_arena_alloc(&parser->arena, node_size(type), (void**)&node);
  if (err != NK_SUCCESS) {
    return err;
  }
  node->type = type;
  *out_node_ptr = node;
  return NK_SUCCESS;
}

static inline nk_error_t
alloc_node_from_token(nk_parser_t* parser, nk_node_type_t type, const token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = alloc_node(parser, type, out_node_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  set_node_span_from_token(parser, *out_node_ptr, tok);
  return NK_SUCCESS;
}

static inline nk_error_t alloc_node_from_bytes(
  nk_parser_t* parser,
  nk_node_type_t type,
  const uint8_t* span_bytes,
  const uint8_t* span_bytes_end,
  nk_node_t** out_node_ptr
) {
  nk_error_t err = alloc_node(parser, type, out_node_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }
  set_node_span_from_bytes(parser, *out_node_ptr, span_bytes, span_bytes_end);
  return NK_SUCCESS;
}

static nk_error_t parse_alt(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);
static nk_error_t parse_concat(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);
static nk_error_t parse_group_alt_body(nk_parser_t* parser, token_t* tok, nk_node_t** out_child_node_ptr);
static nk_error_t parse_atom(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);
static nk_error_t parse_quantifier(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);

static nk_error_t parse_group_alt_body_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_child_node_ptr);

typedef struct {
  bool extended_mode;
  bool ignore_case;
  bool dot_allows_newline;
  bool char_type_is_ascii_only;
  bool posix_char_class_is_ascii_only;
  nk_case_fold_t case_fold;
  bool class_sets;
  bool string_escapes;
  bool unicode_consistent;
  bool strict_escapes;
  bool grapheme_cluster_boundaries;
  bool strict_assertion_quantifiers;
  bool character_names;
  bool possessive_intervals;
} parser_state_t;

static inline void parser_state_save(nk_parser_t* parser, parser_state_t* out_state) {
  out_state->extended_mode = parser->extended_mode;
  out_state->ignore_case = parser->ignore_case;
  out_state->dot_allows_newline = parser->dot_allows_newline;
  out_state->class_sets = parser->class_sets;
  out_state->string_escapes = parser->string_escapes;
  out_state->unicode_consistent = parser->unicode_consistent;
  out_state->strict_escapes = parser->strict_escapes;
  out_state->grapheme_cluster_boundaries = parser->grapheme_cluster_boundaries;
  out_state->strict_assertion_quantifiers = parser->strict_assertion_quantifiers;
  out_state->character_names = parser->character_names;
  out_state->possessive_intervals = parser->possessive_intervals;
  out_state->char_type_is_ascii_only = parser->char_type_is_ascii_only;
  out_state->posix_char_class_is_ascii_only = parser->posix_char_class_is_ascii_only;
  out_state->case_fold = parser->case_fold;
}

static inline void parser_state_apply_option(nk_parser_t* parser, const token_t* tok) {
  parser->extended_mode = tok->data.option.extended_mode;
  parser->ignore_case = tok->data.option.ignore_case;
  parser->dot_allows_newline = tok->data.option.dot_allows_newline;
  parser->char_type_is_ascii_only = tok->data.option.char_type_is_ascii_only;
  parser->posix_char_class_is_ascii_only = tok->data.option.posix_char_class_is_ascii_only;
}

static inline void parser_state_restore(nk_parser_t* parser, const parser_state_t* state) {
  parser->extended_mode = state->extended_mode;
  parser->ignore_case = state->ignore_case;
  parser->dot_allows_newline = state->dot_allows_newline;
  parser->class_sets = state->class_sets;
  parser->string_escapes = state->string_escapes;
  parser->unicode_consistent = state->unicode_consistent;
  parser->strict_escapes = state->strict_escapes;
  parser->grapheme_cluster_boundaries = state->grapheme_cluster_boundaries;
  parser->strict_assertion_quantifiers = state->strict_assertion_quantifiers;
  parser->character_names = state->character_names;
  parser->possessive_intervals = state->possessive_intervals;
  parser->char_type_is_ascii_only = state->char_type_is_ascii_only;
  parser->posix_char_class_is_ascii_only = state->posix_char_class_is_ascii_only;
  parser->case_fold = state->case_fold;
}

// Applies the switches at the head of the pattern (`at_pattern_head`) or a
// group (e.g., `(*class_sets)(*strict_escapes=off)`) to the parser, until the
// end of it (the caller restores the state); the switches of the execution
// settings, only at the head of the pattern, for the rest of the pattern. A
// switch elsewhere is an error of the atom.
static nk_error_t parse_switches(nk_parser_t* parser, token_t* tok, bool at_pattern_head) {
  while (tok->type == TK_SWITCH) {
    bool is_on = tok->data.switch_.is_on;
    switch (tok->data.switch_.kind) {
      case SWITCH_SETTING:
      case SWITCH_UNKNOWN_SETTING:
      {
        nk_error_t err = read_setting_switch(parser, tok, at_pattern_head);
        if (err != NK_SUCCESS) {
          return err;
        }
        break;
      }
      case SWITCH_CLASS_SETS:
        parser->class_sets = is_on;
        break;
      case SWITCH_STRING_ESCAPES:
        parser->string_escapes = is_on;
        break;
      case SWITCH_UNICODE_CONSISTENT:
        parser->unicode_consistent = is_on;
        break;
      case SWITCH_STRICT_ESCAPES:
        parser->strict_escapes = is_on;
        break;
      case SWITCH_GRAPHEME_CLUSTER_BOUNDARIES:
        parser->grapheme_cluster_boundaries = is_on;
        break;
      case SWITCH_STRICT_ASSERTION_QUANTIFIERS:
        parser->strict_assertion_quantifiers = is_on;
        break;
      case SWITCH_CHARACTER_NAMES:
        parser->character_names = is_on;
        break;
      case SWITCH_POSSESSIVE_INTERVALS:
        parser->possessive_intervals = is_on;
        break;
      case SWITCH_CASE_FOLD:
        parser->case_fold.kind = tok->data.switch_.case_fold_kind;
        break;
      case SWITCH_CASE_FOLD_LOCALE:
        parser->case_fold.locale = tok->data.switch_.case_fold_locale;
        break;
      case SWITCH_UNDEFINED:
        break;
    }

    nk_error_t err = ink_lex(parser, tok);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

static nk_error_t parse_group_alt_body_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_child_node_ptr) {
  const uint8_t* open_bytes = tok->span_bytes;
  const uint8_t* open_bytes_end = tok->span_bytes_end;

  // The switches at the head of the group last until its end.
  parser_state_t saved_state;
  parser_state_save(parser, &saved_state);

  nk_error_t err = ink_lex(parser, tok);
  if (err == NK_SUCCESS) {
    err = parse_switches(parser, tok, false);
  }

  nk_node_t* child_node = NULL;
  if (err == NK_SUCCESS) {
    err = parse_alt(parser, tok, &child_node);
  }
  parser_state_restore(parser, &saved_state);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (tok->type != TK_GROUP_CLOSE) {
    set_error_span(parser, open_bytes, open_bytes_end);  // the head of the group
    return NK_ERR_UNTERMINATED_GROUP;
  }

  *out_child_node_ptr = child_node;
  return NK_SUCCESS;
}

// Appends the code of `tok` (`TK_CODE`) to the bytes of a literal, `buf`
// (owned by the arena when it is not empty).
static nk_error_t append_code_to_literal(nk_parser_t* parser, const token_t* tok, nk_pbuf_t* buf) {
  uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
  size_t width;
  nk_error_t err = ink_encode_code(parser->scheme, tok->data.code.value, bytes, sizeof(bytes), &width);
  if (err != NK_SUCCESS) {
    set_error_span(parser, tok->data.code.code_bytes, tok->data.code.code_bytes_end);
    return err;
  }
  nk_pbuf_t code_buf = {.type = NK_PBUF_VIEW, .bytes = bytes, .bytes_end = bytes + width};
  return ink_pbuf_append(&parser->arena, buf, &code_buf);
}

static nk_error_t parse_atom(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  const uint8_t* atom_span_bytes = tok->span_bytes;

  switch (tok->type) {
    case TK_LITERAL:
    {
      nk_node_t* literal_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_LITERAL, tok, &literal_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_literal_node_t* literal = (nk_literal_node_t*)literal_node;
      literal->buf =
        (nk_pbuf_t){.type = NK_PBUF_VIEW, .bytes = tok->data.literal.bytes, .bytes_end = tok->data.literal.bytes_end};
      literal->char_settings = current_char_settings(parser);
      *out_node_ptr = literal_node;
      break;
    }
    case TK_CODE:
    {
      // A literal of the code; under `(*string_escapes)`, of all the codes of
      // one `\u{...}` or `\x{...}`, a string that a quantifier repeats as a
      // whole (e.g., `\u{61 62}+` is `(?:ab)+`).
      nk_pbuf_t buf = {.type = NK_PBUF_VIEW, .bytes = NULL, .bytes_end = NULL};
      nk_error_t err = append_code_to_literal(parser, tok, &buf);
      while (err == NK_SUCCESS && has_more_codes_of_string(parser, tok)) {
        err = ink_lex_code_in_brace(parser, tok);
        if (err == NK_SUCCESS) {
          err = append_code_to_literal(parser, tok, &buf);
        }
      }
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* literal_node = NULL;
      err = alloc_node_from_bytes(parser, NK_NODE_TYPE_LITERAL, atom_span_bytes, tok->span_bytes_end, &literal_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_literal_node_t* literal = (nk_literal_node_t*)literal_node;
      literal->buf = buf;
      literal->char_settings = current_char_settings(parser);

      *out_node_ptr = literal_node;
      break;
    }
    case TK_CHAR_CLASS_OPEN:
    {
      nk_class_expr_t* expr = NULL;
      nk_error_t err = parse_char_class_body(parser, tok->span_bytes, &expr);
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* char_class_node = NULL;
      err = alloc_node_from_bytes(
        parser,
        NK_NODE_TYPE_CHAR_CLASS,
        atom_span_bytes,
        parser->pattern_bytes,
        &char_class_node
      );
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_char_class_node_t* char_class = (nk_char_class_node_t*)char_class_node;

      char_class->class_sets = parser->class_sets;
      char_class->string_escapes = parser->string_escapes;
      char_class->char_settings = current_char_settings(parser);
      char_class->expr = expr;

      *out_node_ptr = char_class_node;
      break;
    }
    case TK_DOT:
    {
      nk_node_t* dot_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_DOT, tok, &dot_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_dot_node_t* dot = (nk_dot_node_t*)dot_node;

      dot->allows_newline = parser->dot_allows_newline;

      *out_node_ptr = dot_node;
      break;
    }
    case TK_ASSERTION:
    {
      nk_node_t* assertion_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_ASSERTION, tok, &assertion_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_assertion_node_t* assertion = (nk_assertion_node_t*)assertion_node;

      nk_assertion_type_t type = tok->data.assertion.type;
      assertion->type = type;
      assertion->charset_mode = current_charset_mode(parser);
      // The word characters of `\b` follow `a`, as the POSIX brackets.
      assertion->is_ascii_only =
        (type == NK_ASSERTION_TYPE_WORD_BOUNDARY || type == NK_ASSERTION_TYPE_NON_WORD_BOUNDARY) &&
        parser->posix_char_class_is_ascii_only;
      assertion->child = NULL;

      *out_node_ptr = assertion_node;
      break;
    }
    case TK_QUANTIFIER:
      return NK_ERR_NOTHING_TO_REPEAT;
    case TK_CHAR_TYPE:
    {
      nk_node_t* char_type_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_CHAR_TYPE, tok, &char_type_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_char_type_node_t* char_type = (nk_char_type_node_t*)char_type_node;

      char_type->char_type = tok->data.char_type.type;
      char_type->is_positive = tok->data.char_type.is_positive;
      char_type->is_ascii_only = parser->char_type_is_ascii_only;
      char_type->char_settings = current_char_settings(parser);

      *out_node_ptr = char_type_node;
      break;
    }
    case TK_CHAR_PROP:
    {
      nk_node_t* char_prop_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_CHAR_PROP, tok, &char_prop_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_char_prop_node_t* char_prop = (nk_char_prop_node_t*)char_prop_node;

      char_prop->char_settings = current_char_settings(parser);
      char_prop->class_sets = parser->class_sets;
      char_prop->string_escapes = parser->string_escapes;
      char_prop->is_positive = tok->data.char_prop.is_positive;
      char_prop->name_buf = tok->data.char_prop.name_buf;
      char_prop->name_offset = span_offset_from_bytes(parser, tok->data.char_prop.name_bytes);
      char_prop->name_length =
        span_length_from_bytes(tok->data.char_prop.name_bytes, tok->data.char_prop.name_bytes_end);

      *out_node_ptr = char_prop_node;
      break;
    }
    case TK_CHAR_NAME:
    {
      nk_node_t* char_name_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_CHAR_NAME, tok, &char_name_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_char_name_node_t* char_name = (nk_char_name_node_t*)char_name_node;

      char_name->char_settings = current_char_settings(parser);
      char_name->string_escapes = parser->string_escapes;
      char_name->name = char_name_ref_from_token(parser, tok);

      *out_node_ptr = char_name_node;
      break;
    }
    case TK_GRAPHEME_CLUSTER:
    {
      nk_node_t* gc_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_GRAPHEME_CLUSTER, tok, &gc_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_grapheme_cluster_node_t* grapheme_cluster = (nk_grapheme_cluster_node_t*)gc_node;

      grapheme_cluster->charset_mode = current_charset_mode(parser);
      *out_node_ptr = gc_node;
      break;
    }
    case TK_KEEP:
    {
      // `\K` written in a look-around (one reached through a call is not the
      // parser's to find).
      if (parser->lookaround_depth > 0) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
        return NK_ERR_KEEP_IN_LOOKAROUND;
      }

      nk_node_t* keep_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_KEEP, tok, &keep_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      *out_node_ptr = keep_node;
      break;
    }
    case TK_NEWLINE:
    {
      nk_node_t* newline_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_NEWLINE, tok, &newline_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      *out_node_ptr = newline_node;
      break;
    }
    case TK_BACK_REF:
    {
      nk_node_t* back_ref_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_BACK_REF, tok, &back_ref_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_back_ref_node_t* back_ref = (nk_back_ref_node_t*)back_ref_node;

      back_ref->char_settings = current_char_settings(parser);
      back_ref->target_kind = tok->data.back_ref.target_kind;
      if (tok->data.back_ref.target_kind == NK_REF_TARGET_KIND_NAME) {
        back_ref->name_buf = tok->data.back_ref.name_buf;
      }
      back_ref->capture_num = tok->data.back_ref.capture_num;
      back_ref->resolved_capture_name_map_entry_index = SIZE_MAX;
      back_ref->resolved_capture_num_count = 0;
      back_ref->has_depth = tok->data.back_ref.has_depth;
      back_ref->depth = tok->data.back_ref.depth;

      *out_node_ptr = back_ref_node;
      break;
    }
    case TK_CALL:
    {
      nk_node_t* call_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_CALL, tok, &call_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_call_node_t* call = (nk_call_node_t*)call_node;
      call->target_kind = tok->data.call.target_kind;
      if (tok->data.call.target_kind == NK_CALL_TARGET_KIND_NAME) {
        call->name_buf = tok->data.call.name_buf;
      }
      call->capture_num = tok->data.call.capture_num;
      call->resolved_capture_num = 0;

      *out_node_ptr = call_node;
      break;
    }
    case TK_GROUP_OPEN:
    {
      parser->num_capture_groups++;
      if (parser->num_capture_groups > INK_MAX_CAPTURE_NUM) {
        return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
      }

      uint32_t capture_num = parser->num_capture_groups;

      nk_node_t* child_node = NULL;
      nk_error_t err = parse_group_alt_body(parser, tok, &child_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* capture_node = NULL;
      err = alloc_node_from_bytes(parser, NK_NODE_TYPE_CAPTURE, atom_span_bytes, tok->span_bytes_end, &capture_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_capture_node_t* capture = (nk_capture_node_t*)capture_node;

      capture->child = child_node;
      capture->has_name = false;
      capture->capture_num = capture_num;

      *out_node_ptr = capture_node;
      break;
    }
    case TK_NAMED_GROUP_OPEN:
    {
      parser->has_named_captures = true;
      parser->num_capture_groups++;
      if (parser->num_capture_groups > INK_MAX_CAPTURE_NUM) {
        return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
      }

      nk_pbuf_t name_buf = tok->data.named_group.name_buf;
      size_t name_offset = span_offset_from_bytes(parser, tok->data.named_group.name_bytes);
      size_t name_length =
        span_length_from_bytes(tok->data.named_group.name_bytes, tok->data.named_group.name_bytes_end);

      nk_node_t* child_node = NULL;
      nk_error_t err = parse_group_alt_body(parser, tok, &child_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* capture_node = NULL;
      err = alloc_node_from_bytes(parser, NK_NODE_TYPE_CAPTURE, atom_span_bytes, tok->span_bytes_end, &capture_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_capture_node_t* capture = (nk_capture_node_t*)capture_node;

      capture->child = child_node;
      capture->has_name = true;
      capture->name_buf = name_buf;
      capture->name_offset = name_offset;
      capture->name_length = name_length;
      capture->capture_num = 0;

      *out_node_ptr = capture_node;
      break;
    }
    case TK_LOOKAROUND_OPEN:
    {
      nk_assertion_type_t type = tok->data.assertion.type;
      parser->lookaround_depth++;
      nk_node_t* child_node = NULL;
      nk_error_t err = parse_group_alt_body(parser, tok, &child_node);
      parser->lookaround_depth--;
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* lookaround_node = NULL;
      err =
        alloc_node_from_bytes(parser, NK_NODE_TYPE_ASSERTION, atom_span_bytes, tok->span_bytes_end, &lookaround_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_assertion_node_t* lookaround = (nk_assertion_node_t*)lookaround_node;

      lookaround->type = type;
      lookaround->charset_mode = current_charset_mode(parser);
      lookaround->is_ascii_only = false;
      lookaround->child = child_node;

      *out_node_ptr = lookaround_node;
      break;
    }
    case TK_ATOMIC_OPEN:
    {
      nk_node_t* child_node = NULL;
      nk_error_t err = parse_group_alt_body(parser, tok, &child_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* atomic_node = NULL;
      err = alloc_node_from_bytes(parser, NK_NODE_TYPE_ATOMIC, atom_span_bytes, tok->span_bytes_end, &atomic_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_atomic_node_t* atomic = (nk_atomic_node_t*)atomic_node;

      atomic->child = child_node;

      *out_node_ptr = atomic_node;
      break;
    }
    case TK_ABSENCE_OPEN:
    {
      nk_node_t* child_node = NULL;
      nk_error_t err = parse_group_alt_body(parser, tok, &child_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* absence_node = NULL;
      err = alloc_node_from_bytes(parser, NK_NODE_TYPE_ABSENCE, atom_span_bytes, tok->span_bytes_end, &absence_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_absence_node_t* absence = (nk_absence_node_t*)absence_node;

      absence->child = child_node;

      *out_node_ptr = absence_node;
      break;
    }
    case TK_OPTION_GROUP_OPEN:
    {
      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);
      parser_state_apply_option(parser, tok);

      nk_node_t* child_node = NULL;
      nk_error_t err = parse_group_alt_body(parser, tok, &child_node);
      if (err != NK_SUCCESS) {
        parser_state_restore(parser, &saved_state);
        return err;
      }

      nk_node_t* group_node = NULL;
      err = alloc_node_from_bytes(parser, NK_NODE_TYPE_GROUP, atom_span_bytes, tok->span_bytes_end, &group_node);
      if (err != NK_SUCCESS) {
        parser_state_restore(parser, &saved_state);
        return err;
      }
      nk_group_node_t* group = (nk_group_node_t*)group_node;

      parser_state_restore(parser, &saved_state);

      group->child = child_node;

      *out_node_ptr = group_node;
      break;
    }
    case TK_OPTION:
    {
      // The rest of the enclosing group is nested in the option (e.g.,
      // `a(?i)b(?m)c`).
      nk_error_t err = enter_parse_depth(parser);
      if (err != NK_SUCCESS) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
        return err;
      }

      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);
      parser_state_apply_option(parser, tok);

      err = ink_lex(parser, tok);
      if (err != NK_SUCCESS) {
        parser_state_restore(parser, &saved_state);
        leave_parse_depth(parser);
        return err;
      }

      nk_node_t* child_node = NULL;
      err = parse_alt(parser, tok, &child_node);
      leave_parse_depth(parser);
      if (err != NK_SUCCESS) {
        parser_state_restore(parser, &saved_state);
        return err;
      }

      nk_node_t* group_node = NULL;
      err = alloc_node_from_bytes(
        parser,
        NK_NODE_TYPE_GROUP,
        atom_span_bytes,
        node_span_end_bytes(parser, child_node),
        &group_node
      );
      if (err != NK_SUCCESS) {
        parser_state_restore(parser, &saved_state);
        return err;
      }
      nk_group_node_t* group = (nk_group_node_t*)group_node;

      parser_state_restore(parser, &saved_state);

      group->child = child_node;

      *out_node_ptr = group_node;

      // The next token is already lexed in `parse_alt`, so we return here
      // without lexing the next token again.
      return NK_SUCCESS;
    }
    case TK_CONDITIONAL_OPEN:
    {
      uint32_t capture_num = tok->data.back_ref.capture_num;
      nk_ref_target_kind_t target_kind = tok->data.back_ref.target_kind;
      nk_pbuf_t name_buf = tok->data.back_ref.name_buf;
      bool has_depth = tok->data.back_ref.has_depth;
      int32_t depth = tok->data.back_ref.depth;
      const uint8_t* open_bytes = tok->span_bytes;
      const uint8_t* open_bytes_end = tok->span_bytes_end;

      nk_error_t err = enter_parse_depth(parser);
      if (err != NK_SUCCESS) {
        set_error_span(parser, open_bytes, open_bytes_end);
        return err;
      }

      // The switches at the head of the group last until its end (both
      // branches).
      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);

      err = ink_lex(parser, tok);
      if (err == NK_SUCCESS) {
        err = parse_switches(parser, tok, false);
      }

      nk_node_t* yes_node = NULL;
      if (err == NK_SUCCESS) {
        err = parse_concat(parser, tok, &yes_node);
      }

      nk_node_t* no_node = NULL;
      if (err == NK_SUCCESS && tok->type == TK_ALT) {
        err = ink_lex(parser, tok);
        if (err == NK_SUCCESS) {
          err = parse_concat(parser, tok, &no_node);
        }
      }
      parser_state_restore(parser, &saved_state);
      leave_parse_depth(parser);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (tok->type == TK_ALT) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes_end);  // the second `|`
        return NK_ERR_TOO_MANY_CONDITIONAL_BRANCHES;
      }
      if (tok->type != TK_GROUP_CLOSE) {
        set_error_span(parser, open_bytes, open_bytes_end);  // the head of the group
        return NK_ERR_UNTERMINATED_GROUP;
      }

      nk_node_t* conditional_node = NULL;
      err = alloc_node_from_bytes(
        parser,
        NK_NODE_TYPE_CONDITIONAL,
        atom_span_bytes,
        tok->span_bytes_end,
        &conditional_node
      );
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_conditional_node_t* conditional = (nk_conditional_node_t*)conditional_node;

      conditional->target_kind = target_kind;
      if (target_kind == NK_REF_TARGET_KIND_NAME) {
        conditional->name_buf = name_buf;
      }
      conditional->capture_num = capture_num;
      conditional->resolved_capture_name_map_entry_index = SIZE_MAX;
      conditional->resolved_capture_num_count = 0;
      conditional->has_depth = has_depth;
      conditional->depth = depth;
      conditional->yes_child = yes_node;
      conditional->no_child = no_node;

      *out_node_ptr = conditional_node;
      break;
    }
    case TK_GROUP_CLOSE:
      return NK_ERR_UNMATCHED_CLOSE_PARENTHESIS;
    case TK_END:
      return NK_ERR_PARSER_BUG;  // a sequence ends before the end of the pattern
    case TK_SWITCH:
      // Switches are read at the head of the pattern or a group (`parse_switches`).
      set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
      return NK_ERR_MISPLACED_SWITCH;
    default:
      return NK_ERR_PARSER_BUG;
  }

  nk_error_t err = ink_lex(parser, tok);
  if (err != NK_SUCCESS) {
    *out_node_ptr = NULL;
    return err;
  }

  return NK_SUCCESS;
}

static nk_error_t parse_quantifier(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = parse_atom(parser, tok, out_node_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }

  while (tok->type == TK_QUANTIFIER) {
    // What the quantifier repeats, in non-capturing groups or not. Under
    // `(*strict_assertion_quantifiers)` (where the quantifier is), an anchor
    // or a lookaround cannot be repeated (e.g., `^*`, `(?=a)*`, `(?:^)*`). A
    // quantifier on a quantifier may be redundant (e.g., `a?*`, `(?:a?)*`).
    const nk_node_t* target = *out_node_ptr;
    while (target->type == NK_NODE_TYPE_GROUP) {
      target = ((const nk_group_node_t*)target)->child;
    }
    if (parser->strict_assertion_quantifiers && target->type == NK_NODE_TYPE_ASSERTION) {
      *out_node_ptr = NULL;
      set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
      return NK_ERR_QUANTIFIED_ASSERTION;
    }
    if (target->type == NK_NODE_TYPE_QUANTIFIER) {
      const nk_quantifier_node_t* inner = (const nk_quantifier_node_t*)target;
      warn_nested_quantifier(parser, simple_quantifier_of(inner->min, inner->has_max, inner->max, inner->type), tok);
    }

    nk_node_t* quantifier_node = NULL;
    err = alloc_node_from_bytes(
      parser,
      NK_NODE_TYPE_QUANTIFIER,
      node_span_begin_bytes(parser, *out_node_ptr),
      tok->span_bytes_end,
      &quantifier_node
    );
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }
    nk_quantifier_node_t* quantifier = (nk_quantifier_node_t*)quantifier_node;

    quantifier->child = *out_node_ptr;
    quantifier->min = tok->data.quantifier.min;
    quantifier->has_max = tok->data.quantifier.has_max;
    quantifier->max = tok->data.quantifier.max;
    quantifier->type = tok->data.quantifier.type;

    *out_node_ptr = quantifier_node;

    err = ink_lex(parser, tok);
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }
  }

  return NK_SUCCESS;
}

static nk_error_t parse_concat(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  if (tok->type == TK_ALT || tok->type == TK_GROUP_CLOSE || tok->type == TK_END) {
    nk_node_t* empty_node = NULL;
    nk_error_t err = alloc_node_from_bytes(parser, NK_NODE_TYPE_CONCAT, tok->span_bytes, tok->span_bytes, &empty_node);
    if (err != NK_SUCCESS) {
      return err;
    }
    nk_concat_node_t* empty = (nk_concat_node_t*)empty_node;
    empty->children = NULL;
    empty->children_len = 0;

    *out_node_ptr = empty_node;
    return NK_SUCCESS;
  }

  nk_error_t err = parse_quantifier(parser, tok, out_node_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (tok->type == TK_ALT || tok->type == TK_GROUP_CLOSE || tok->type == TK_END) {
    return NK_SUCCESS;
  }

  size_t concat_children_cap = 0;
  nk_node_t** concat_children = NULL;
  err = arena_array_reserve(parser, (void**)&concat_children, 0, &concat_children_cap, sizeof(nk_node_t*));
  if (err != NK_SUCCESS) {
    *out_node_ptr = NULL;
    return err;
  }

  bool last_child_is_string = (*out_node_ptr)->type == NK_NODE_TYPE_LITERAL;

  size_t concat_children_len = 0;
  concat_children[concat_children_len++] = *out_node_ptr;

  while (true) {
    err = arena_array_reserve(
      parser,
      (void**)&concat_children,
      concat_children_len,
      &concat_children_cap,
      sizeof(nk_node_t*)
    );
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }

    concat_children[concat_children_len] = NULL;
    err = parse_quantifier(parser, tok, &concat_children[concat_children_len++]);
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }

    if (concat_children[concat_children_len - 1]->type == NK_NODE_TYPE_LITERAL) {
      if (last_child_is_string) {
        nk_node_t* last_literal_node = concat_children[concat_children_len - 2];
        nk_node_t* new_literal_node = concat_children[concat_children_len - 1];

        nk_error_t err = ink_pbuf_append(
          &parser->arena,
          &((nk_literal_node_t*)last_literal_node)->buf,
          &((nk_literal_node_t*)new_literal_node)->buf
        );
        if (err != NK_SUCCESS) {
          *out_node_ptr = NULL;
          return err;
        }

        set_node_span_from_bytes(
          parser,
          last_literal_node,
          node_span_begin_bytes(parser, last_literal_node),
          node_span_end_bytes(parser, new_literal_node)
        );

        concat_children[--concat_children_len] = NULL;
      }

      last_child_is_string = true;
    } else {
      last_child_is_string = false;
    }

    if (tok->type == TK_ALT || tok->type == TK_GROUP_CLOSE || tok->type == TK_END) {
      break;
    }
  }

  if (concat_children_len == 1) {
    *out_node_ptr = concat_children[0];
    return NK_SUCCESS;
  }

  nk_node_t* concat_node = NULL;
  err = alloc_node_from_bytes(
    parser,
    NK_NODE_TYPE_CONCAT,
    node_span_begin_bytes(parser, concat_children[0]),
    node_span_end_bytes(parser, concat_children[concat_children_len - 1]),
    &concat_node
  );
  if (err != NK_SUCCESS) {
    *out_node_ptr = NULL;
    return err;
  }
  nk_concat_node_t* concat = (nk_concat_node_t*)concat_node;

  concat->children = concat_children;
  concat->children_len = concat_children_len;

  *out_node_ptr = concat_node;
  return NK_SUCCESS;
}

static nk_error_t parse_alt(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = parse_concat(parser, tok, out_node_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (tok->type != TK_ALT) {
    return NK_SUCCESS;
  }

  size_t alt_children_cap = 0;
  nk_node_t** alt_children = NULL;
  err = arena_array_reserve(parser, (void**)&alt_children, 0, &alt_children_cap, sizeof(nk_node_t*));
  if (err != NK_SUCCESS) {
    *out_node_ptr = NULL;
    return err;
  }

  size_t alt_children_len = 0;
  alt_children[alt_children_len++] = *out_node_ptr;

  while (tok->type == TK_ALT) {
    err = ink_lex(parser, tok);
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }

    err = arena_array_reserve(parser, (void**)&alt_children, alt_children_len, &alt_children_cap, sizeof(nk_node_t*));
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }

    alt_children[alt_children_len] = NULL;
    err = parse_concat(parser, tok, &alt_children[alt_children_len++]);
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }
  }

  nk_node_t* alt_node = NULL;
  err = alloc_node_from_bytes(
    parser,
    NK_NODE_TYPE_ALT,
    node_span_begin_bytes(parser, alt_children[0]),
    node_span_end_bytes(parser, alt_children[alt_children_len - 1]),
    &alt_node
  );
  if (err != NK_SUCCESS) {
    *out_node_ptr = NULL;
    return err;
  }
  nk_alt_node_t* alt = (nk_alt_node_t*)alt_node;

  alt->children = alt_children;
  alt->children_len = alt_children_len;

  *out_node_ptr = alt_node;
  return NK_SUCCESS;
}

static nk_error_t parse_group_alt_body(nk_parser_t* parser, token_t* tok, nk_node_t** out_child_node_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
    return err;
  }

  err = parse_group_alt_body_impl(parser, tok, out_child_node_ptr);
  leave_parse_depth(parser);
  return err;
}

nk_error_t nk_parser_parse(nk_parser_t* parser, nk_node_t** out_node_ptr) {
  *out_node_ptr = NULL;
  ink_stack_base_init(parser);

  token_t tok;
  nk_error_t err = ink_lex(parser, &tok);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_switches(parser, &tok, true);
  if (err == NK_SUCCESS) {
    err = parse_alt(parser, &tok, out_node_ptr);
  }
  if (err != NK_SUCCESS) {
    if (parser->error_bytes == NULL) {
      parser->error_bytes = tok.span_bytes;
      parser->error_bytes_end = tok.span_bytes_end;
    }

    return err;
  }

  if (parser->code_escape_brace_bytes != NULL || tok.type != TK_END) {
    *out_node_ptr = NULL;

    if (parser->code_escape_brace_bytes != NULL) {
      set_error_span(parser, parser->code_escape_brace_bytes, parser->code_escape_brace_bytes_end);
      return NK_ERR_UNTERMINATED_CODE_ESCAPE;
    }

    if (tok.type == TK_GROUP_CLOSE) {
      parser->error_bytes = tok.span_bytes;
      parser->error_bytes_end = tok.span_bytes_end;
      return NK_ERR_UNMATCHED_CLOSE_PARENTHESIS;
    }

    return NK_ERR_PARSER_BUG;
  }

  if (parser->warnings_error != NK_SUCCESS) {
    *out_node_ptr = NULL;
    return parser->warnings_error;
  }

  return NK_SUCCESS;
}
