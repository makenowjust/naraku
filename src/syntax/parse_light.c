#include <naraku/syntax.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/lex.h>
#include <naraku/internal/syntax.h>

#include <stdint.h>  // for SIZE_MAX

// The light parser (`ink_parse_light`, for `nk_prism_parse_regexp`): it
// decides as the parser (`nk_parser_parse`) and the resolution of the
// references (`nk_parser_postprocess`) do, without building the tree. It shares the lexer with the parser, and follows
// the same steps of parsing (the same tokens in the same order, the same depths), so that the errors, their places, and
// the warnings are the same.
//
// In place of a tree, a step tells only whether what it parsed is an
// assertion and which quantifier it is, which is all that the parser looks at
// in the tree when parsing (an assertion cannot be repeated under
// `(*strict_assertion_quantifiers)`, and a quantifier on a quantifier may be
// warned of). The references are recorded in the order the resolution visits
// them, and resolved after parsing.

// ==========================================================================
//
// The references:
//
// ==========================================================================

typedef enum {
  REF_BACK_REF,
  REF_CONDITIONAL,
  REF_CALL,
} ref_kind_t;

typedef struct {
  ref_kind_t kind;
  // `nk_ref_target_kind_t` for a back reference and a condition,
  // `nk_call_target_kind_t` for a call.
  int target_kind;
  nk_pbuf_t name_buf;
  uint32_t capture_num;
  const uint8_t* span_bytes;
  const uint8_t* span_bytes_end;
} ref_t;

// A name of a named group, and its span as written in the pattern.
typedef struct {
  nk_pbuf_t name_buf;
  const uint8_t* name_bytes;
  const uint8_t* name_bytes_end;
} group_name_t;

typedef struct {
  nk_parser_t* parser;

  // The references, in the order of the resolution (the order of their
  // beginnings in the pattern).
  ref_t* refs;
  size_t refs_len;
  size_t refs_cap;

  // The names of the named groups, in the order of the groups.
  group_name_t* group_names;
  size_t group_names_len;
  size_t group_names_cap;
} light_parser_t;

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

// Records a reference; `*out_index` is its index (to set the end of the span
// of a condition later), or SIZE_MAX if it is not recorded.
static nk_error_t add_ref(light_parser_t* light, ref_t ref, size_t* out_index) {
  if (out_index != NULL) {
    *out_index = SIZE_MAX;
  }
  int name_kind = ref.kind == REF_CALL ? (int)NK_CALL_TARGET_KIND_NAME : (int)NK_REF_TARGET_KIND_NAME;
  if (ref.target_kind == name_kind && ref.name_buf.bytes >= ref.name_buf.bytes_end) {
    return NK_SUCCESS;  // a reference whose target was an error, after recovering
  }
  nk_error_t err =
    arena_array_reserve(light->parser, (void**)&light->refs, light->refs_len, &light->refs_cap, sizeof(ref_t));
  if (err != NK_SUCCESS) {
    return err;
  }
  if (out_index != NULL) {
    *out_index = light->refs_len;
  }
  light->refs[light->refs_len++] = ref;
  return NK_SUCCESS;
}

static nk_error_t add_group_name(light_parser_t* light, const token_t* tok) {
  if (tok->data.named_group.name_buf.bytes >= tok->data.named_group.name_buf.bytes_end) {
    return NK_SUCCESS;  // a group whose name was an error, after recovering
  }
  nk_error_t err = arena_array_reserve(
    light->parser,
    (void**)&light->group_names,
    light->group_names_len,
    &light->group_names_cap,
    sizeof(group_name_t)
  );
  if (err != NK_SUCCESS) {
    return err;
  }
  light->group_names[light->group_names_len++] = (group_name_t){
    .name_buf = tok->data.named_group.name_buf,
    .name_bytes = tok->data.named_group.name_bytes,
    .name_bytes_end = tok->data.named_group.name_bytes_end,
  };
  return NK_SUCCESS;
}

// ==========================================================================
//
// Parsing (the same steps as src/syntax/parse.c, without the tree):
//
// ==========================================================================

// Enters a group or a character class, as src/syntax/parse.c.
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

static inline bool is_char_class_operator(token_type_t type) {
  return type == TK_CHAR_CLASS_INTERSECTION || type == TK_CHAR_CLASS_DIFFERENCE ||
         type == TK_CHAR_CLASS_SYMMETRIC_DIFFERENCE;
}

static inline bool ends_char_class_operand(const token_t* tok) {
  return tok->type == TK_CHAR_CLASS_CLOSE || tok->type == TK_END || is_char_class_operator(tok->type);
}

static inline bool is_char_class_range_end_token(token_type_t type) {
  return type == TK_CODE || type == TK_CHAR_CLASS_LITERAL_CODE || type == TK_CHAR_CLASS_LITERAL_HYPHEN ||
         type == TK_CHAR_NAME;
}

// Checks the code of `tok` (`TK_CODE`) as the parser encodes it
// (`*out_is_valid`): a code given up after an error is not checked.
static nk_error_t light_check_code(nk_parser_t* parser, const token_t* tok, bool* out_is_valid) {
  *out_is_valid = false;
  if (tok->data.code.is_given_up) {
    return NK_SUCCESS;
  }
  nk_error_t err = ink_encode_code_check(parser->scheme, tok->data.code.value);
  if (err != NK_SUCCESS) {
    set_error_span(parser, tok->data.code.code_bytes, tok->data.code.code_bytes_end);
    // After recovering, the code is not an end of a range to check.
    return recover_from_error(parser, err);
  }
  *out_is_valid = true;
  return NK_SUCCESS;
}

// Checks the code of `tok` (`TK_CODE`), and under `(*string_escapes)` the
// codes after it in the braces of the same `\u{...}` or `\x{...}`, which are
// one string with it (`*out_is_string`): `tok` is left at the token of the
// last one. `*out_is_valid` is of the first code.
static nk_error_t light_parse_codes(nk_parser_t* parser, token_t* tok, bool* out_is_valid, bool* out_is_string) {
  *out_is_string = false;
  nk_error_t err = light_check_code(parser, tok, out_is_valid);
  while (err == NK_SUCCESS && parser->string_escapes && parser->code_escape_brace_bytes != NULL) {
    *out_is_string = true;
    err = ink_lex_code_in_brace(parser, tok);
    if (err == NK_SUCCESS) {
      bool is_valid;
      err = light_check_code(parser, tok, &is_valid);
    }
  }
  return err;
}

// An item of a class, as far as a range looks at it: its span, its code (of a
// character other than a name), and whether it is a string (which is not an
// end of a range).
typedef struct {
  const uint8_t* span_bytes;
  const uint8_t* span_bytes_end;
  bool has_code;
  uint32_t code;
  bool is_string;
} class_item_t;

// Whether the item `item`, whose first token is of `first_tok_type`, can be an
// end of a range, as src/syntax/parse.c.
static inline bool is_char_class_range_end(token_type_t first_tok_type, const class_item_t* item) {
  return is_char_class_range_end_token(first_tok_type) && !item->is_string;
}

// Parses a string disjunction after `\q{` (`open_tok`) through `}`, as
// src/syntax/parse.c. An escape of a set in it is given up.
static nk_error_t light_parse_string_disjunction(nk_parser_t* parser, const token_t* open_tok) {
  token_t tok;
  while (true) {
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
        err = recover_from_error(parser, NK_ERR_SET_IN_STRING_DISJUNCTION);
        break;
      case TK_CODE:
      {
        bool is_valid;
        bool is_string;
        err = light_parse_codes(parser, &tok, &is_valid, &is_string);
        break;
      }
      case TK_CHAR_CLASS_LITERAL_CODE:
      case TK_CHAR_NAME:
      case TK_STRING_DISJUNCTION_ALT:
        break;
      case TK_STRING_DISJUNCTION_CLOSE:
        return NK_SUCCESS;
      default:
        return NK_ERR_PARSER_BUG;
    }
    if (err != NK_SUCCESS) {
      return err;
    }
  }
}

static nk_error_t light_parse_char_class_item(light_parser_t* light, token_t* tok, class_item_t* out_item);
static nk_error_t light_parse_char_class_operand(light_parser_t* light, token_t* tok, bool* out_is_empty);
static nk_error_t light_parse_char_class_body(light_parser_t* light, const uint8_t* char_class_open_span_bytes);

static nk_error_t light_parse_char_class_item(light_parser_t* light, token_t* tok, class_item_t* out_item) {
  nk_parser_t* parser = light->parser;
  out_item->span_bytes = tok->span_bytes;
  out_item->span_bytes_end = tok->span_bytes_end;
  out_item->has_code = false;
  out_item->code = 0;
  out_item->is_string = false;

  switch (tok->type) {
    case TK_CHAR_CLASS_OPEN:
    {
      nk_error_t err = light_parse_char_class_body(light, tok->span_bytes);
      if (err != NK_SUCCESS) {
        return err;
      }
      out_item->span_bytes_end = parser->pattern_bytes;
      return NK_SUCCESS;
    }
    case TK_CODE:
    {
      uint32_t code = tok->data.code.value;
      bool is_valid;
      nk_error_t err = light_parse_codes(parser, tok, &is_valid, &out_item->is_string);
      if (err != NK_SUCCESS) {
        return err;
      }
      out_item->span_bytes_end = tok->span_bytes_end;
      // A code given up, or of an error, is not an end of a range to check.
      out_item->has_code = is_valid && !out_item->is_string;
      out_item->code = code;
      return NK_SUCCESS;
    }
    case TK_STRING_DISJUNCTION_OPEN:
    {
      nk_error_t err = light_parse_string_disjunction(parser, tok);
      if (err != NK_SUCCESS) {
        return err;
      }
      out_item->span_bytes_end = parser->pattern_bytes;
      out_item->is_string = true;
      return NK_SUCCESS;
    }
    case TK_CHAR_CLASS_LITERAL_CODE:
      out_item->has_code = true;
      out_item->code = tok->data.code.value;
      return NK_SUCCESS;
    case TK_CHAR_CLASS_LITERAL_HYPHEN:
      out_item->has_code = true;
      out_item->code = '-';
      return NK_SUCCESS;
    case TK_CHAR_NAME:
    case TK_CHAR_TYPE:
    case TK_CHAR_PROP:
    case TK_POSIX_CHAR_CLASS:
      return NK_SUCCESS;
    default:
      return NK_ERR_PARSER_BUG;
  }
}

static nk_error_t light_parse_char_class_operand(light_parser_t* light, token_t* tok, bool* out_is_empty) {
  nk_parser_t* parser = light->parser;
  *out_is_empty = true;

  while (!ends_char_class_operand(tok)) {
    token_t begin_tok = *tok;
    class_item_t item;
    nk_error_t err = light_parse_char_class_item(light, tok, &item);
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

      if (!is_char_class_range_end(begin_tok.type, &item)) {
        set_error_span(parser, item.span_bytes, item.span_bytes_end);
        err = recover_from_error(parser, NK_ERR_INVALID_CHAR_CLASS_RANGE);
        if (err != NK_SUCCESS) {
          return err;
        }
      }

      token_type_t end_tok_type = tok->type;
      class_item_t end_item;
      err = light_parse_char_class_item(light, tok, &end_item);
      if (err != NK_SUCCESS) {
        return err;
      }

      // One error for a range: an end is not checked after the beginning is
      // wrong (e.g., `[\w-\d]`).
      if (is_char_class_range_end(begin_tok.type, &item) && !is_char_class_range_end(end_tok_type, &end_item)) {
        set_error_span(parser, end_item.span_bytes, end_item.span_bytes_end);
        err = recover_from_error(parser, NK_ERR_INVALID_CHAR_CLASS_RANGE);
        if (err != NK_SUCCESS) {
          return err;
        }
      }

      // The order of an end given by a name is not decided by the parser.
      if (item.has_code && end_item.has_code && item.code > end_item.code) {
        set_error_span(parser, item.span_bytes, end_item.span_bytes_end);
        err = recover_from_error(parser, NK_ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER);
        if (err != NK_SUCCESS) {
          return err;
        }
      }

      err = ink_lex_in_char_class(parser, tok, CC_STATE_WAIT_RANGE_BEGIN);
      if (err != NK_SUCCESS) {
        return err;
      }
    }

    *out_is_empty = false;
  }

  return NK_SUCCESS;
}

static nk_error_t light_parse_char_class_body_impl(light_parser_t* light, const uint8_t* char_class_open_span_bytes) {
  nk_parser_t* parser = light->parser;

  token_t tok;
  nk_error_t err = ink_lex_in_char_class(parser, &tok, CC_STATE_BEGIN);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (tok.type == TK_CHAR_CLASS_NEGATION) {
    err = ink_lex_in_char_class(parser, &tok, CC_STATE_BEGIN_AFTER_NEGATION);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  if (tok.type == TK_CHAR_CLASS_CLOSE) {
    set_error_span(parser, char_class_open_span_bytes, tok.span_bytes_end);
    return recover_from_error(parser, NK_ERR_EMPTY_CHAR_CLASS);  // the class ends
  }

  bool is_empty = true;
  err = light_parse_char_class_operand(light, &tok, &is_empty);
  if (err != NK_SUCCESS) {
    return err;
  }

  size_t operands_len = 0;
  token_type_t operator_type = TK_CHAR_CLASS_INTERSECTION;

  while (is_char_class_operator(tok.type)) {
    if (is_empty) {
      set_error_span(parser, tok.span_bytes, tok.span_bytes_end);
      err = recover_from_error(parser, NK_ERR_EMPTY_CHAR_CLASS_OPERAND);
      if (err != NK_SUCCESS) {
        return err;
      }
    }
    if (operands_len > 0 && tok.type != operator_type) {
      set_error_span(parser, tok.span_bytes, tok.span_bytes_end);
      err = recover_from_error(parser, NK_ERR_MIXED_CHAR_CLASS_OPERATORS);
      if (err != NK_SUCCESS) {
        return err;
      }
    }
    operator_type = tok.type;
    operands_len++;

    token_t operator_tok = tok;
    err = ink_lex_in_char_class(parser, &tok, CC_STATE_WAIT_RANGE_BEGIN);
    if (err != NK_SUCCESS) {
      return err;
    }

    err = light_parse_char_class_operand(light, &tok, &is_empty);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (is_empty) {
      set_error_span(parser, operator_tok.span_bytes, operator_tok.span_bytes_end);
      err = recover_from_error(parser, NK_ERR_EMPTY_CHAR_CLASS_OPERAND);
      if (err != NK_SUCCESS) {
        return err;
      }
      is_empty = false;  // as if the operand were not empty
    }
  }

  if (tok.type != TK_CHAR_CLASS_CLOSE) {
    set_error_span_to_char_at(parser, char_class_open_span_bytes);  // `[`
    return NK_ERR_UNTERMINATED_CHAR_CLASS;
  }
  if (is_empty) {
    return NK_ERR_PARSER_BUG;
  }
  return NK_SUCCESS;
}

static nk_error_t light_parse_char_class_body(light_parser_t* light, const uint8_t* char_class_open_span_bytes) {
  nk_error_t err = enter_parse_depth(light->parser);
  if (err != NK_SUCCESS) {
    set_error_span_to_char_at(light->parser, char_class_open_span_bytes);  // `[`
    return err;
  }
  err = light_parse_char_class_body_impl(light, char_class_open_span_bytes);
  leave_parse_depth(light->parser);
  return err;
}

// The outside of the classes. Each step tells the shape of what it parsed,
// as far as the parser looks at its node when parsing: whether it is an
// assertion (an anchor or a lookaround), and which quantifier it is, maybe
// in groups of options.
typedef struct {
  bool is_assertion;
  // The simple quantifier that it is (`SIMPLE_QUANTIFIER_NONE` if it is none
  // or not a quantifier).
  simple_quantifier_t quantifier;
} light_shape_t;

// The shape of anything else (e.g., a literal, a sequence of two or more).
#define LIGHT_SHAPE_OTHER ((light_shape_t){.is_assertion = false, .quantifier = SIMPLE_QUANTIFIER_NONE})

// The shape of the quantifier `tok` on anything.
static inline light_shape_t light_shape_of_quantifier(const token_t* tok) {
  return (light_shape_t){
    .is_assertion = false,
    .quantifier = simple_quantifier_of(
      tok->data.quantifier.min,
      tok->data.quantifier.has_max,
      tok->data.quantifier.max,
      tok->data.quantifier.type
    ),
  };
}

static nk_error_t light_parse_alt(light_parser_t* light, token_t* tok, light_shape_t* out_shape);
static nk_error_t light_parse_concat(light_parser_t* light, token_t* tok, light_shape_t* out_shape);
static nk_error_t light_parse_group_alt_body(light_parser_t* light, token_t* tok, light_shape_t* out_shape);
static nk_error_t light_parse_quantifier(light_parser_t* light, token_t* tok, light_shape_t* out_shape);

typedef struct {
  bool is_extended_mode;
  bool is_ignore_case;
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

static inline void parser_state_save(const nk_parser_t* parser, parser_state_t* out_state) {
  out_state->is_extended_mode = parser->is_extended_mode;
  out_state->is_ignore_case = parser->is_ignore_case;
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
  parser->is_extended_mode = tok->data.option.is_extended_mode;
  parser->is_ignore_case = tok->data.option.is_ignore_case;
  parser->dot_allows_newline = tok->data.option.dot_allows_newline;
  parser->char_type_is_ascii_only = tok->data.option.char_type_is_ascii_only;
  parser->posix_char_class_is_ascii_only = tok->data.option.posix_char_class_is_ascii_only;
}

static inline void parser_state_restore(nk_parser_t* parser, const parser_state_t* state) {
  parser->is_extended_mode = state->is_extended_mode;
  parser->is_ignore_case = state->is_ignore_case;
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

// The switches at the head of the pattern (`at_pattern_head`) or a group, as
// src/syntax/parse.c.
static nk_error_t light_parse_switches(nk_parser_t* parser, token_t* tok, bool at_pattern_head) {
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
        parser->case_fold.mode = tok->data.switch_.case_fold_mode;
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

static nk_error_t light_parse_group_alt_body_impl(light_parser_t* light, token_t* tok, light_shape_t* out_shape) {
  nk_parser_t* parser = light->parser;
  const uint8_t* open_bytes = tok->span_bytes;
  const uint8_t* open_bytes_end = tok->span_bytes_end;
  parser_state_t saved_state;
  parser_state_save(parser, &saved_state);

  nk_error_t err = ink_lex(parser, tok);
  if (err == NK_SUCCESS) {
    err = light_parse_switches(parser, tok, false);
  }
  if (err == NK_SUCCESS) {
    err = light_parse_alt(light, tok, out_shape);
  }
  parser_state_restore(parser, &saved_state);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (tok->type != TK_GROUP_CLOSE) {
    set_error_span(parser, open_bytes, open_bytes_end);  // the head of the group
    return NK_ERR_UNTERMINATED_GROUP;
  }
  return NK_SUCCESS;
}

// Parses an atom: inlined into its only caller, `light_parse_quantifier`, so
// that an element of a sequence is one call.
NARAKU_INLINE nk_error_t light_parse_atom(light_parser_t* light, token_t* tok, light_shape_t* out_shape) {
  nk_parser_t* parser = light->parser;
  const uint8_t* atom_span_bytes = tok->span_bytes;
  *out_shape = LIGHT_SHAPE_OTHER;

  switch (tok->type) {
    case TK_LITERAL:
    case TK_DOT:
    case TK_CHAR_TYPE:
    case TK_CHAR_PROP:
    case TK_CHAR_NAME:
    case TK_GRAPHEME_CLUSTER:
    case TK_NEWLINE:
      break;
    case TK_CODE:
    {
      // Under `(*string_escapes)`, the codes of one `\u{...}` or `\x{...}`
      // are one string (one atom).
      bool is_valid;
      bool is_string;
      nk_error_t err = light_parse_codes(parser, tok, &is_valid, &is_string);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_CHAR_CLASS_OPEN:
    {
      nk_error_t err = light_parse_char_class_body(light, tok->span_bytes);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_ASSERTION:
      *out_shape = (light_shape_t){.is_assertion = true, .quantifier = SIMPLE_QUANTIFIER_NONE};
      break;
    case TK_QUANTIFIER:
    {
      // The quantifier repeats nothing (as if it were not).
      set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
      nk_error_t err = recover_from_error(parser, NK_ERR_NOTHING_TO_REPEAT);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_KEEP:
      if (parser->lookaround_depth > 0) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
        nk_error_t err = recover_from_error(parser, NK_ERR_KEEP_IN_LOOKAROUND);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      break;
    case TK_BACK_REF:
    {
      ref_t ref = {
        .kind = REF_BACK_REF,
        .target_kind = (int)tok->data.back_ref.target_kind,
        .name_buf = tok->data.back_ref.name_buf,
        .capture_num = tok->data.back_ref.capture_num,
        .span_bytes = tok->span_bytes,
        .span_bytes_end = tok->span_bytes_end,
      };
      nk_error_t err = add_ref(light, ref, NULL);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_CALL:
    {
      ref_t ref = {
        .kind = REF_CALL,
        .target_kind = (int)tok->data.call.target_kind,
        .name_buf = tok->data.call.name_buf,
        .capture_num = tok->data.call.capture_num,
        .span_bytes = tok->span_bytes,
        .span_bytes_end = tok->span_bytes_end,
      };
      nk_error_t err = add_ref(light, ref, NULL);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_GROUP_OPEN:
    {
      parser->num_capture_groups++;
      if (parser->num_capture_groups > INK_MAX_CAPTURE_NUM) {
        return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
      }
      light_shape_t shape = LIGHT_SHAPE_OTHER;
      nk_error_t err = light_parse_group_alt_body(light, tok, &shape);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_NAMED_GROUP_OPEN:
    {
      parser->has_named_captures = true;
      parser->num_capture_groups++;
      if (parser->num_capture_groups > INK_MAX_CAPTURE_NUM) {
        return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
      }
      nk_error_t err = add_group_name(light, tok);
      if (err != NK_SUCCESS) {
        return err;
      }
      light_shape_t shape = LIGHT_SHAPE_OTHER;
      err = light_parse_group_alt_body(light, tok, &shape);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_LOOKAROUND_OPEN:
    {
      parser->lookaround_depth++;
      light_shape_t shape = LIGHT_SHAPE_OTHER;
      nk_error_t err = light_parse_group_alt_body(light, tok, &shape);
      parser->lookaround_depth--;
      if (err != NK_SUCCESS) {
        return err;
      }
      *out_shape = (light_shape_t){.is_assertion = true, .quantifier = SIMPLE_QUANTIFIER_NONE};
      break;
    }
    case TK_ATOMIC_OPEN:
    case TK_ABSENCE_OPEN:
    {
      light_shape_t shape = LIGHT_SHAPE_OTHER;
      nk_error_t err = light_parse_group_alt_body(light, tok, &shape);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_OPTION_GROUP_OPEN:
    {
      // A group of options is a group around its contents.
      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);
      parser_state_apply_option(parser, tok);
      nk_error_t err = light_parse_group_alt_body(light, tok, out_shape);
      parser_state_restore(parser, &saved_state);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    case TK_OPTION:
    {
      // The rest of the enclosing group is nested in the option.
      nk_error_t err = enter_parse_depth(parser);
      if (err != NK_SUCCESS) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
        return err;
      }

      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);
      parser_state_apply_option(parser, tok);

      err = ink_lex(parser, tok);
      if (err == NK_SUCCESS) {
        err = light_parse_alt(light, tok, out_shape);
      }
      parser_state_restore(parser, &saved_state);
      leave_parse_depth(parser);
      // The next token is already lexed by `light_parse_alt`.
      return err;
    }
    case TK_CONDITIONAL_OPEN:
    {
      // The condition is resolved before the references in its branches.
      ref_t ref = {
        .kind = REF_CONDITIONAL,
        .target_kind = (int)tok->data.back_ref.target_kind,
        .name_buf = tok->data.back_ref.name_buf,
        .capture_num = tok->data.back_ref.capture_num,
        .span_bytes = atom_span_bytes,
        .span_bytes_end = NULL,
      };
      size_t ref_index = 0;
      nk_error_t err = add_ref(light, ref, &ref_index);
      if (err != NK_SUCCESS) {
        return err;
      }
      const uint8_t* open_bytes = tok->span_bytes;
      const uint8_t* open_bytes_end = tok->span_bytes_end;

      err = enter_parse_depth(parser);
      if (err != NK_SUCCESS) {
        set_error_span(parser, open_bytes, open_bytes_end);
        return err;
      }

      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);

      err = ink_lex(parser, tok);
      if (err == NK_SUCCESS) {
        err = light_parse_switches(parser, tok, false);
      }
      light_shape_t shape = LIGHT_SHAPE_OTHER;
      if (err == NK_SUCCESS) {
        err = light_parse_concat(light, tok, &shape);
      }
      if (err == NK_SUCCESS && tok->type == TK_ALT) {
        err = ink_lex(parser, tok);
        if (err == NK_SUCCESS) {
          err = light_parse_concat(light, tok, &shape);
        }
      }
      // A branch more than two (read on, when recovering).
      while (err == NK_SUCCESS && tok->type == TK_ALT) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes_end);  // the second `|`
        err = recover_from_error(parser, NK_ERR_TOO_MANY_CONDITIONAL_BRANCHES);
        if (err == NK_SUCCESS) {
          err = ink_lex(parser, tok);
        }
        if (err == NK_SUCCESS) {
          err = light_parse_concat(light, tok, &shape);
        }
      }
      parser_state_restore(parser, &saved_state);
      leave_parse_depth(parser);
      if (err != NK_SUCCESS) {
        return err;
      }
      if (tok->type != TK_GROUP_CLOSE) {
        set_error_span(parser, open_bytes, open_bytes_end);  // the head of the group
        return NK_ERR_UNTERMINATED_GROUP;
      }
      if (ref_index != SIZE_MAX) {
        light->refs[ref_index].span_bytes_end = tok->span_bytes_end;
      }
      break;
    }
    case TK_GROUP_CLOSE:
      return NK_ERR_UNMATCHED_CLOSE_PARENTHESIS;
    case TK_END:
      return NK_ERR_PARSER_BUG;  // a sequence ends before the end of the pattern
    case TK_SWITCH:
    {
      set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
      nk_error_t err = recover_from_error(parser, NK_ERR_MISPLACED_SWITCH);
      if (err != NK_SUCCESS) {
        return err;
      }
      break;
    }
    default:
      return NK_ERR_PARSER_BUG;
  }

  return ink_lex(parser, tok);
}

static nk_error_t light_parse_quantifier(light_parser_t* light, token_t* tok, light_shape_t* out_shape) {
  nk_error_t err = light_parse_atom(light, tok, out_shape);
  if (err != NK_SUCCESS) {
    return err;
  }

  while (tok->type == TK_QUANTIFIER) {
    // Under `(*strict_assertion_quantifiers)`, an anchor or a lookaround
    // cannot be repeated.
    if (light->parser->strict_assertion_quantifiers && out_shape->is_assertion) {
      set_error_span(light->parser, tok->span_bytes, tok->span_bytes_end);
      err = recover_from_error(light->parser, NK_ERR_QUANTIFIED_ASSERTION);
      if (err != NK_SUCCESS) {
        return err;
      }
    }
    warn_nested_quantifier(light->parser, out_shape->quantifier, tok);
    // A repeated assertion is not an assertion (e.g., the second `*` of
    // `^**`): it is the quantifier.
    *out_shape = light_shape_of_quantifier(tok);

    err = ink_lex(light->parser, tok);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  return NK_SUCCESS;
}

static inline bool ends_concat(const token_t* tok) {
  return tok->type == TK_ALT || tok->type == TK_GROUP_CLOSE || tok->type == TK_END;
}

// Parses an element of a sequence. A literal (most of a pattern) is read
// here, without the steps of a quantifier and an atom. Inlined into its only
// caller, `light_parse_concat`.
NARAKU_INLINE nk_error_t light_parse_element(light_parser_t* light, token_t* tok, light_shape_t* out_shape) {
  nk_parser_t* parser = light->parser;
  if (tok->type != TK_LITERAL) {
    return light_parse_quantifier(light, tok, out_shape);
  }

  *out_shape = LIGHT_SHAPE_OTHER;
  nk_error_t err = ink_lex(parser, tok);
  while (err == NK_SUCCESS && tok->type == TK_QUANTIFIER) {
    warn_nested_quantifier(parser, out_shape->quantifier, tok);
    *out_shape = light_shape_of_quantifier(tok);
    err = ink_lex(parser, tok);
  }
  return err;
}

static nk_error_t light_parse_concat(light_parser_t* light, token_t* tok, light_shape_t* out_shape) {
  *out_shape = LIGHT_SHAPE_OTHER;
  if (ends_concat(tok)) {
    return NK_SUCCESS;
  }

  // A sequence of one element is the element itself; one of more elements is
  // neither an assertion nor a quantifier (the literals in a row are one
  // element, but neither either).
  bool is_first = true;
  while (true) {
    light_shape_t shape = LIGHT_SHAPE_OTHER;
    nk_error_t err = light_parse_element(light, tok, &shape);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (ends_concat(tok)) {
      *out_shape = is_first ? shape : LIGHT_SHAPE_OTHER;
      return NK_SUCCESS;
    }
    is_first = false;
  }
}

static nk_error_t light_parse_alt(light_parser_t* light, token_t* tok, light_shape_t* out_shape) {
  nk_error_t err = light_parse_concat(light, tok, out_shape);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (tok->type != TK_ALT) {
    return NK_SUCCESS;
  }

  *out_shape = LIGHT_SHAPE_OTHER;
  while (tok->type == TK_ALT) {
    err = ink_lex(light->parser, tok);
    if (err != NK_SUCCESS) {
      return err;
    }
    light_shape_t shape = LIGHT_SHAPE_OTHER;
    err = light_parse_concat(light, tok, &shape);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

static nk_error_t light_parse_group_alt_body(light_parser_t* light, token_t* tok, light_shape_t* out_shape) {
  nk_error_t err = enter_parse_depth(light->parser);
  if (err != NK_SUCCESS) {
    set_error_span(light->parser, tok->span_bytes, tok->span_bytes_end);
    return err;
  }
  err = light_parse_group_alt_body_impl(light, tok, out_shape);
  leave_parse_depth(light->parser);
  return err;
}

// ==========================================================================
//
// The resolution of the references (as src/syntax/postprocess.c):
//
// ==========================================================================

static nk_error_t build_capture_entries(light_parser_t* light) {
  nk_parser_t* parser = light->parser;
  if (parser->has_named_captures) {
    // Only the named groups are captures, numbered in their order.
    for (size_t i = 0; i < light->group_names_len; i++) {
      size_t entry_index = SIZE_MAX;
      const group_name_t* group_name = &light->group_names[i];
      nk_error_t err = ink_capture_entry_for_name(parser, &group_name->name_buf, &entry_index);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_capture_entry_t* entry = &parser->capture_entries[entry_index];
      if (entry->capture_nums_len == 0) {  // the first group of the name
        entry->name_offset = (size_t)(group_name->name_bytes - parser->pattern_bytes_begin);
        entry->name_length = (size_t)(group_name->name_bytes_end - group_name->name_bytes);
      }
      err = ink_append_capture_num(&parser->arena, entry, (uint32_t)(i + 1));
      if (err != NK_SUCCESS) {
        return err;
      }
    }
    parser->num_capture_groups = (uint32_t)light->group_names_len;
  }
  // Without the names, the table is not made: the group of the number `n` is
  // the `n`-th, which `num_capture_groups` tells.
  return NK_SUCCESS;
}

static nk_error_t ref_error(nk_parser_t* parser, const ref_t* ref, nk_error_t err) {
  set_error_span(parser, ref->span_bytes, ref->span_bytes_end);
  return recover_from_error(parser, err);
}

// The same rules and errors as the resolution of the parser
// (`nk_parser_postprocess`).
static nk_error_t resolve_ref(nk_parser_t* parser, const ref_t* ref) {
  bool by_name = false;
  bool by_capture_num = false;
  switch (ref->kind) {
    case REF_BACK_REF:
    case REF_CONDITIONAL:
      by_name = ref->target_kind == (int)NK_REF_TARGET_KIND_NAME;
      by_capture_num = ref->target_kind == (int)NK_REF_TARGET_KIND_CAPTURE_NUM;
      break;
    case REF_CALL:
      if (ref->target_kind == (int)NK_CALL_TARGET_KIND_ROOT) {
        return NK_SUCCESS;
      }
      by_name = ref->target_kind == (int)NK_CALL_TARGET_KIND_NAME;
      by_capture_num = ref->target_kind == (int)NK_CALL_TARGET_KIND_CAPTURE_NUM;
      break;
  }

  if (parser->has_named_captures) {
    if (!by_name) {
      return ref_error(parser, ref, NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS);
    }
    size_t entry_index = SIZE_MAX;
    if (ink_find_capture_entry(parser, &ref->name_buf, &entry_index) != NK_SUCCESS) {
      return ref_error(parser, ref, NK_ERR_UNDEFINED_GROUP);
    }
    // A call needs one group of the name.
    if (ref->kind == REF_CALL && parser->capture_entries[entry_index].capture_nums_len != 1) {
      return ref_error(parser, ref, NK_ERR_AMBIGUOUS_SUBEXP_CALL);
    }
    return NK_SUCCESS;
  }

  // Without named groups, a name refers to no group.
  if (!by_capture_num || ref->capture_num == 0 || ref->capture_num > parser->num_capture_groups) {
    return ref_error(parser, ref, NK_ERR_UNDEFINED_GROUP);
  }
  return NK_SUCCESS;
}

static nk_error_t resolve_refs(light_parser_t* light) {
  nk_parser_t* parser = light->parser;
  ink_clear_capture_data(parser);
  parser->error_bytes = NULL;
  parser->error_bytes_end = NULL;

  nk_error_t err = build_capture_entries(light);
  if (err != NK_SUCCESS) {
    return err;
  }
  for (size_t i = 0; i < light->refs_len; i++) {
    err = resolve_ref(parser, &light->refs[i]);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

// ==========================================================================
//
// The entry:
//
// ==========================================================================

static nk_error_t parse_light(light_parser_t* light) {
  nk_parser_t* parser = light->parser;

  token_t tok;
  nk_error_t err = ink_lex(parser, &tok);
  if (err != NK_SUCCESS) {
    return err;
  }

  light_shape_t shape = LIGHT_SHAPE_OTHER;
  err = light_parse_switches(parser, &tok, true);
  if (err == NK_SUCCESS) {
    err = light_parse_alt(light, &tok, &shape);
  }
  while (err == NK_SUCCESS && tok.type == TK_GROUP_CLOSE && parser->code_escape_brace_bytes == NULL) {
    // A `)` without its group: when recovering, read on after it.
    set_error_span(parser, tok.span_bytes, tok.span_bytes_end);
    err = recover_from_error(parser, NK_ERR_UNMATCHED_CLOSE_PARENTHESIS);
    if (err == NK_SUCCESS) {
      err = ink_lex(parser, &tok);
    }
    if (err == NK_SUCCESS) {
      err = light_parse_alt(light, &tok, &shape);
    }
  }
  if (err != NK_SUCCESS) {
    if (parser->error_bytes == NULL) {
      parser->error_bytes = tok.span_bytes;
      parser->error_bytes_end = tok.span_bytes_end;
    }
    return err;
  }

  if (parser->code_escape_brace_bytes != NULL) {
    set_error_span(parser, parser->code_escape_brace_bytes, parser->code_escape_brace_bytes_end);
    return NK_ERR_UNTERMINATED_CODE_ESCAPE;
  }
  if (tok.type != TK_END) {
    return NK_ERR_PARSER_BUG;
  }
  if (parser->warnings_error != NK_SUCCESS) {
    return parser->warnings_error;
  }

  err = resolve_refs(light);
  if (err != NK_SUCCESS) {
    return err;
  }
  return parser->warnings_error;
}

// Sorts the errors recovered from by their places (`offset`), keeping the
// order in which they were found at the same place: they are found out of
// that order when an error is reported at the end of what it is about (e.g.,
// a group not closed), and the errors of the references are found after
// parsing. A merge sort, with a buffer in the arena.
static nk_error_t sort_errors_by_offset(nk_parser_t* parser) {
  size_t n = parser->errors_len;
  bool is_sorted = true;
  for (size_t i = 1; is_sorted && i < n; i++) {
    is_sorted = parser->errors[i - 1].offset <= parser->errors[i].offset;
  }
  if (is_sorted) {
    return NK_SUCCESS;
  }

  if (n > SIZE_MAX / sizeof(nk_parser_error_t)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_parser_error_t* buffer = NULL;
  nk_error_t err = ink_arena_alloc(&parser->arena, n * sizeof(nk_parser_error_t), (void**)&buffer);
  if (err != NK_SUCCESS) {
    return err;
  }
  nk_parser_error_t* src = parser->errors;
  nk_parser_error_t* dst = buffer;
  for (size_t width = 1; width < n; width *= 2) {
    for (size_t lo = 0; lo < n; lo += 2 * width) {
      size_t mid = n - lo > width ? lo + width : n;
      size_t hi = n - mid > width ? mid + width : n;
      size_t i = lo;
      size_t j = mid;
      size_t k = lo;
      while (i < mid && j < hi) {
        dst[k++] = src[j].offset < src[i].offset ? src[j++] : src[i++];
      }
      while (i < mid) {
        dst[k++] = src[i++];
      }
      while (j < hi) {
        dst[k++] = src[j++];
      }
    }
    nk_parser_error_t* tmp = src;
    src = dst;
    dst = tmp;
  }
  if (src != parser->errors) {
    for (size_t i = 0; i < n; i++) {
      parser->errors[i] = src[i];
    }
  }
  return NK_SUCCESS;
}

nk_error_t ink_parse_light(nk_parser_t* parser) {
  light_parser_t light = {.parser = parser};
  ink_stack_base_init(parser);

  nk_error_t err = parse_light(&light);
  if (!parser->recovers_errors) {
    return err;
  }

  // The error that stops parsing is the last of the errors.
  if (err != NK_SUCCESS) {
    const uint8_t* bytes = parser->error_bytes != NULL ? parser->error_bytes : parser->pattern_bytes;
    const uint8_t* bytes_end =
      parser->error_bytes_end != NULL && parser->error_bytes_end >= bytes ? parser->error_bytes_end : bytes;
    nk_error_t add_err =
      ink_parser_add_error(parser, err, (size_t)(bytes - parser->pattern_bytes_begin), (size_t)(bytes_end - bytes));
    if (add_err != NK_SUCCESS) {
      return add_err;
    }
  }
  if (parser->errors_len == 0) {
    return NK_SUCCESS;
  }

  // The first error found is the one of the parser.
  nk_parser_error_t first = parser->errors[0];
  parser->error_bytes = parser->pattern_bytes_begin + first.offset;
  parser->error_bytes_end = parser->error_bytes + first.length;
  nk_error_t sort_err = sort_errors_by_offset(parser);
  if (sort_err != NK_SUCCESS) {
    return sort_err;
  }
  return first.error;
}
