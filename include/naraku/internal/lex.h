/**
 * @file naraku/internal/lex.h
 */

#ifndef NARAKU_INTERNAL_LEX_H
#define NARAKU_INTERNAL_LEX_H

#include <naraku/syntax.h>
#include <naraku/internal/syntax.h>

#define INK_MAX_CAPTURE_NUM 65535u

typedef enum {
  TK_END,
  TK_LITERAL,
  TK_CODE,
  TK_CHAR_CLASS_OPEN,
  TK_CHAR_PROP,
  TK_CHAR_NAME,
  TK_CHAR_TYPE,
  TK_DOT,
  TK_NEWLINE,
  TK_GRAPHEME_CLUSTER,
  TK_KEEP,
  TK_BACK_REF,
  TK_CALL,
  TK_ASSERTION,
  TK_GROUP_OPEN,
  TK_FLAG_GROUP_OPEN,
  TK_INLINE_FLAGS,
  TK_SWITCH,
  TK_NAMED_GROUP_OPEN,
  TK_LOOKAROUND_OPEN,
  TK_ATOMIC_OPEN,
  TK_ABSENCE_OPEN,
  TK_CONDITIONAL_OPEN,
  TK_GROUP_CLOSE,
  TK_QUANTIFIER,
  TK_ALT,

  TK_CHAR_CLASS_LITERAL_CODE,
  TK_CHAR_CLASS_NEGATION,
  TK_CHAR_CLASS_LITERAL_HYPHEN,
  TK_CHAR_CLASS_RANGE_HYPHEN,
  TK_CHAR_CLASS_CLOSE,
  TK_CHAR_CLASS_INTERSECTION,
  TK_CHAR_CLASS_DIFFERENCE,
  TK_CHAR_CLASS_SYMMETRIC_DIFFERENCE,
  TK_POSIX_BRACKET,
  TK_STRING_DISJUNCTION_OPEN,

  TK_STRING_DISJUNCTION_ALT,
  TK_STRING_DISJUNCTION_CLOSE,
} token_type_t;

typedef enum {
  SWITCH_CLASS_SETS,
  SWITCH_STRING_ESCAPES,
  SWITCH_UNICODE_CONSISTENT,
  SWITCH_STRICT_ESCAPES,
  SWITCH_GRAPHEME_CLUSTER_BOUNDARIES,
  SWITCH_STRICT_ASSERTION_QUANTIFIERS,
  SWITCH_CHARACTER_NAMES,
  SWITCH_POSSESSIVE_INTERVALS,
  SWITCH_STRICT_CLASS_RANGES,
  SWITCH_CASE_FOLD,
  SWITCH_CASE_FOLD_LOCALE,
  SWITCH_SETTING,
  SWITCH_UNKNOWN_SETTING,
  // Given up after an error, when the parser recovers from errors.
  SWITCH_UNDEFINED,
} switch_kind_t;

typedef struct {
  token_type_t type;
  const uint8_t* span_bytes INK_COUNTED_BY(span_bytes_len);
  size_t span_bytes_len;
  union {
    struct {
      const uint8_t* bytes INK_COUNTED_BY(bytes_len);
      size_t bytes_len;
    } literal;
    struct {
      uint32_t value;
      // Then `value` is no code.
      bool is_given_up;
      const uint8_t* code_bytes INK_COUNTED_BY(code_bytes_len);
      size_t code_bytes_len;
    } code;
    struct {
      bool is_positive;
      nk_char_type_t type;
    } char_type;
    struct {
      bool is_positive;
      ink_pbuf_t name_buf;
      const uint8_t* name_bytes INK_COUNTED_BY(name_bytes_len);
      size_t name_bytes_len;
    } char_prop;
    struct {
      ink_pbuf_t name_buf;
      const uint8_t* name_bytes INK_COUNTED_BY(name_bytes_len);
      size_t name_bytes_len;
    } char_name;
    struct {
      nk_ref_target_kind_t target_kind;
      ink_pbuf_t name_buf;
      uint32_t capture_num;
      bool has_depth;
      int32_t depth;
    } back_ref;
    struct {
      nk_assertion_type_t type;
    } assertion;
    struct {
      uint32_t min;
      bool has_max;
      uint32_t max;
      nk_quantifier_type_t type;
    } quantifier;
    struct {
      bool extended_mode;
      bool ignore_case;
      bool dot_allows_newline;
      bool char_type_is_ascii_only;
      bool posix_bracket_is_ascii_only;
      bool has_flags;
    } flags;
    struct {
      switch_kind_t kind;
      bool is_on;
      nk_case_fold_kind_t case_fold_kind;
      nk_case_fold_locale_t case_fold_locale;
      nk_execution_setting_t setting;
      uint64_t setting_value;  // in nanoseconds for `(*timeout=...)`
    } switch_;
    struct {
      ink_pbuf_t name_buf;
      // The name as written, with its escapes.
      const uint8_t* name_bytes INK_COUNTED_BY(name_bytes_len);
      size_t name_bytes_len;
    } named_group;
    struct {
      nk_call_target_kind_t target_kind;
      ink_pbuf_t name_buf;
      uint32_t capture_num;
    } call;
    struct {
      bool is_first;
      bool is_last;
    } literal_hyphen;
    struct {
      bool is_positive;
      nk_posix_bracket_t char_class;
    } posix_bracket;
  } data;
} token_t;

static inline const uint8_t* token_end(const token_t* tok) {
  return ink_bytes_end(tok->span_bytes, tok->span_bytes_len);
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

typedef enum lex_cc_state {
  CC_STATE_BEGIN,
  CC_STATE_BEGIN_AFTER_NEGATION,
  CC_STATE_WAIT_RANGE_BEGIN,
  CC_STATE_HAS_RANGE_BEGIN,
  CC_STATE_WAIT_RANGE_END,
  CC_STATE_AFTER_LEADING_NESTED_CLASSES,
} lex_cc_state_t;

// As in Onigmo, `-` after nested classes is a character, unless a character is before them.
static inline lex_cc_state_t char_class_state_after_item(
  const ink_parser_t* parser,
  token_type_t item_type,
  bool* hyphen_after_class_is_char,
  bool* is_leading
) {
  if (item_type != TK_CHAR_CLASS_OPEN) {
    *hyphen_after_class_is_char = false;
    *is_leading = false;
    return CC_STATE_HAS_RANGE_BEGIN;
  }
  if (!*hyphen_after_class_is_char || parser->group.strict_class_ranges) {
    return CC_STATE_HAS_RANGE_BEGIN;
  }
  return *is_leading ? CC_STATE_AFTER_LEADING_NESTED_CLASSES : CC_STATE_WAIT_RANGE_BEGIN;
}

static inline nk_charset_mode_t current_charset_mode(const ink_parser_t* parser) {
  return parser->group.unicode_consistent ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
}

static inline nk_char_settings_t current_char_settings(const ink_parser_t* parser) {
  return (nk_char_settings_t){
    .ignore_case = parser->group.ignore_case,
    .case_fold = parser->group.case_fold,
    .charset_mode = current_charset_mode(parser),
  };
}

static inline void set_error_span(ink_parser_t* parser, const uint8_t* error_bytes, size_t error_bytes_len) {
  parser->error_bytes = error_bytes;
  parser->error_bytes_len = error_bytes_len;
}

static inline void set_error_span_to_current(ink_parser_t* parser, const uint8_t* error_bytes) {
  set_error_span(parser, error_bytes, ink_bytes_len(error_bytes, parser->pattern_bytes_cursor));
}

static inline size_t invalid_char_len(nk_scheme_t scheme, const uint8_t* bytes, const uint8_t* end) {
  size_t len = 1;
  while (len < (size_t)(end - bytes) && nk_scheme_next(scheme, bytes, len + 1).status == NK_CHAR_INCOMPLETE) {
    len++;
  }
  return len;
}

static inline void set_error_span_to_char_at(ink_parser_t* parser, const uint8_t* bytes) {
  nk_char_t r = nk_scheme_next(parser->scheme, bytes, (size_t)(parser->pattern_bytes_end - bytes));
  set_error_span(
    parser,
    bytes,
    r.status == NK_CHAR_VALID ? r.len : invalid_char_len(parser->scheme, bytes, parser->pattern_bytes_end)
  );
}

// An error in recording the warning is returned at the end of parsing.
static inline void
report_warning(ink_parser_t* parser, nk_warning_t warning, const uint8_t* warning_bytes, size_t warning_bytes_len) {
  if (!parser->records_warnings) {
    return;
  }
  nk_error_t err = ink_parser_add_warning(parser, warning, ink_parser_offset(parser, warning_bytes), warning_bytes_len);
  if (err != NK_SUCCESS && parser->warnings_error == NK_SUCCESS) {
    parser->warnings_error = err;
  }
}

// Only for an error that keeps the structure of the pattern: a parser that
// recovers goes on as if the construct were right.
static inline nk_error_t recover_from_error(ink_parser_t* parser, nk_error_t err) {
  if (!parser->recovers_errors) {
    return err;
  }
  size_t offset =
    ink_parser_offset(parser, parser->error_bytes != NULL ? parser->error_bytes : parser->pattern_bytes_cursor);
  size_t length = parser->error_bytes_len;
  parser->error_bytes = NULL;
  parser->error_bytes_len = 0;
  return ink_parser_add_error(parser, err, offset, length);
}

static inline nk_error_t check_code(ink_parser_t* parser, const token_t* tok, bool* out_is_valid) {
  *out_is_valid = false;
  if (tok->data.code.is_given_up) {
    return NK_SUCCESS;
  }
  nk_error_t err = ink_encode_code_check(parser->scheme, tok->data.code.value);
  if (err != NK_SUCCESS) {
    set_error_span(parser, tok->data.code.code_bytes, tok->data.code.code_bytes_len);
    return recover_from_error(parser, err);
  }
  *out_is_valid = true;
  return NK_SUCCESS;
}

static inline void apply_group_flags(ink_parser_t* parser, const token_t* tok) {
  parser->group.extended_mode = tok->data.flags.extended_mode;
  parser->group.ignore_case = tok->data.flags.ignore_case;
  parser->group.dot_allows_newline = tok->data.flags.dot_allows_newline;
  parser->group.char_type_is_ascii_only = tok->data.flags.char_type_is_ascii_only;
  parser->group.posix_bracket_is_ascii_only = tok->data.flags.posix_bracket_is_ascii_only;
}

nk_error_t ink_parse_switches(ink_parser_t* parser, token_t* tok, bool at_pattern_head);

typedef enum {
  SIMPLE_QUANTIFIER_NONE,
  SIMPLE_QUANTIFIER_OPTIONAL,
  SIMPLE_QUANTIFIER_STAR,
  SIMPLE_QUANTIFIER_PLUS,
  SIMPLE_QUANTIFIER_RELUCTANT_OPTIONAL,
  SIMPLE_QUANTIFIER_RELUCTANT_STAR,
  SIMPLE_QUANTIFIER_RELUCTANT_PLUS,
} simple_quantifier_t;

// A possessive quantifier is none: it is an atomic group around the greedy one.
static inline simple_quantifier_t
simple_quantifier_of(uint32_t min, bool has_max, uint32_t max, nk_quantifier_type_t type) {
  simple_quantifier_t greedy;
  if (min == 0 && has_max && max == 1) {
    greedy = SIMPLE_QUANTIFIER_OPTIONAL;
  } else if (min == 0 && !has_max) {
    greedy = SIMPLE_QUANTIFIER_STAR;
  } else if (min == 1 && !has_max) {
    greedy = SIMPLE_QUANTIFIER_PLUS;
  } else {
    return SIMPLE_QUANTIFIER_NONE;
  }

  switch (type) {
    case NK_QUANTIFIER_TYPE_GREEDY:
      return greedy;
    case NK_QUANTIFIER_TYPE_RELUCTANT:
      return greedy + (SIMPLE_QUANTIFIER_RELUCTANT_OPTIONAL - SIMPLE_QUANTIFIER_OPTIONAL);
    case NK_QUANTIFIER_TYPE_POSSESSIVE:
      break;
  }
  return SIMPLE_QUANTIFIER_NONE;
}

// The pairs of NOT_REDUNDANT try the matches in an order that no single
// quantifier does: `(?:a+)??` tries the empty string first, then the most `a`s.
static inline void warn_nested_quantifier(ink_parser_t* parser, simple_quantifier_t inner, const token_t* tok) {
  if (inner == SIMPLE_QUANTIFIER_NONE) {
    return;
  }
  nk_quantifier_type_t type = tok->data.quantifier.type;
  simple_quantifier_t outer = simple_quantifier_of(
    tok->data.quantifier.min,
    tok->data.quantifier.has_max,
    tok->data.quantifier.max,
    type == NK_QUANTIFIER_TYPE_POSSESSIVE ? NK_QUANTIFIER_TYPE_GREEDY : type
  );
  if (outer == SIMPLE_QUANTIFIER_NONE) {
    return;
  }

  static const uint8_t NOT_REDUNDANT[] = {
    [SIMPLE_QUANTIFIER_OPTIONAL] = 1u << SIMPLE_QUANTIFIER_RELUCTANT_PLUS,
    [SIMPLE_QUANTIFIER_PLUS] = 1u << SIMPLE_QUANTIFIER_RELUCTANT_OPTIONAL,
    [SIMPLE_QUANTIFIER_RELUCTANT_PLUS] =
      (1u << SIMPLE_QUANTIFIER_OPTIONAL) | (1u << SIMPLE_QUANTIFIER_STAR) | (1u << SIMPLE_QUANTIFIER_PLUS),
  };
  if ((NOT_REDUNDANT[inner] >> outer) & 1u) {
    return;
  }
  report_warning(parser, NK_WARN_REDUNDANT_NESTED_QUANTIFIER, tok->span_bytes, tok->span_bytes_len);
}

/** On an error, the place of the error is set. */
nk_error_t ink_lex(ink_parser_t* parser, token_t* out_token);

static inline nk_error_t lex_group_body_start(ink_parser_t* parser, token_t* tok) {
  nk_error_t err = ink_lex(parser, tok);
  if (err == NK_SUCCESS && tok->type == TK_SWITCH) {
    return ink_parse_switches(parser, tok, false);
  }
  return err;
}

/**
 * Passes over the literals that `ink_lex` would read next one by one, each a
 * character of ASCII, and returns whether there were any.
 */
bool ink_lex_skip_literals(ink_parser_t* parser);

/**
 * Extends `tok`, a literal of a character of ASCII, by the literals that
 * `ink_lex` would read next one by one, but the last of them when a token
 * after it may repeat it.
 */
void ink_lex_join_literals(ink_parser_t* parser, token_t* tok);

nk_error_t ink_lex_in_char_class(ink_parser_t* parser, token_t* out_token, lex_cc_state_t state);

static inline nk_error_t lex_char_class_range_end(ink_parser_t* parser, token_t* tok, const token_t* begin_tok) {
  if (begin_tok->type == TK_CHAR_CLASS_LITERAL_HYPHEN && begin_tok->data.literal_hyphen.is_first) {
    report_warning(
      parser,
      NK_WARN_LITERAL_HYPHEN_AT_BEGINNING_OF_CHAR_CLASS,
      begin_tok->span_bytes,
      begin_tok->span_bytes_len
    );
  }

  nk_error_t err = ink_lex_in_char_class(parser, tok, CC_STATE_WAIT_RANGE_END);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (tok->type == TK_CHAR_CLASS_LITERAL_HYPHEN && tok->data.literal_hyphen.is_last) {
    report_warning(parser, NK_WARN_LITERAL_HYPHEN_AT_END_OF_CHAR_CLASS, tok->span_bytes, tok->span_bytes_len);
  }

  return NK_SUCCESS;
}

/** `TK_END` at the end of the pattern, where the string disjunction is not closed. */
nk_error_t ink_lex_in_string_disjunction(ink_parser_t* parser, token_t* out_token);

/** Only while `parser->code_escape_brace_bytes` is not `NULL`. */
nk_error_t ink_lex_code_in_brace(ink_parser_t* parser, token_t* out_token);

// The reading of a pattern by its characters and escapes, without its tokens:

/** After its `#`. */
nk_error_t ink_lex_skip_extended_comment(ink_parser_t* parser);

/** After its `(?#`. */
nk_error_t ink_lex_skip_comment_group(ink_parser_t* parser, bool* out_is_closed);

typedef enum {
  ESCAPE_OUT_OF_CHAR_CLASS,
  ESCAPE_IN_CHAR_CLASS,
  ESCAPE_IN_NAME,
} lex_escape_place_t;

/** The text that an escape opens, such as the name of `\k<...>` and `\p{...}`. */
typedef struct {
  uint32_t letter;           // that after `\`
  uint32_t terminator;       // 0 without a text
  lex_escape_place_t place;  // that of the escapes in the text
} lex_escaped_text_t;

/**
 * After the `\` at `escape_bytes`, checks an escape without a token or a
 * warning. Of an escape that opens a text, only the opening is read.
 */
nk_error_t ink_lex_escape(
  ink_parser_t* parser,
  const uint8_t* escape_bytes,
  lex_escape_place_t place,
  lex_escaped_text_t* out_text
);

#endif  // NARAKU_INTERNAL_LEX_H
