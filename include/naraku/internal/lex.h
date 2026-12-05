/**
 * @file naraku/internal/lex.h
 *
 * The lexer of the patterns (src/syntax/lex.c), shared by the parser and the
 * light parser. Internal to the syntax.
 */

#ifndef NARAKU_INTERNAL_LEX_H
#define NARAKU_INTERNAL_LEX_H

#include <naraku/syntax.h>
#include <naraku/internal/syntax.h>

/**
 * The largest number of capture groups, which is also the largest number in
 * a reference (e.g., `\k<n>`, `\g<n>`, `(?(n)...)`).
 */
#define INK_MAX_CAPTURE_NUM 65535u

// The tokens of the lexer.
typedef enum {
  TK_END,
  TK_LITERAL,            // a multibyte character literal
  TK_CODE,               // e.g., `\n`, `\t`, `\xHH`, `\uHHHH`, `\u{...}`
  TK_CHAR_CLASS_OPEN,    // `[`
  TK_CHAR_PROP,          // e.g., `\p{Lu}`, `\P{Lu}`
  TK_CHAR_NAME,          // `\N{...}` under `(*character_names)`
  TK_CHAR_TYPE,          // e.g., `\d`, `\w`, `\s`, `\h`
  TK_DOT,                // `.`
  TK_NEWLINE,            // `\R`
  TK_GRAPHEME_CLUSTER,   // `\X`
  TK_KEEP,               // `\K`
  TK_BACK_REF,           // e.g., `\1`, `\k<name>`, `\k'name'`
  TK_CALL,               // e.g., `\g<name>`, `\g'name'`
  TK_ASSERTION,          // e.g., `^`, `$`, `\b`
  TK_GROUP_OPEN,         // `(`
  TK_OPTION_GROUP_OPEN,  // `(?imxdau-imx:`
  TK_OPTION,             // `(?imxdau-imx)`
  TK_SWITCH,             // `(*name)`, `(*name=off)`, `(*name=value)`
  TK_NAMED_GROUP_OPEN,   // `(?<name>`, `(?'name'`
  TK_LOOKAROUND_OPEN,    // `(?=`, `(?!`, `(?<=`, `(?<!`
  TK_ATOMIC_OPEN,        // `(?>`
  TK_ABSENCE_OPEN,       // `(?~`
  TK_CONDITIONAL_OPEN,   // `(?(condition)`
  TK_GROUP_CLOSE,        // `)`
  TK_QUANTIFIER,         // e.g., `*`, `+`, `?`, `{m,n}`
  TK_ALT,                // `|`

  // Only available in character class context:
  TK_CHAR_CLASS_LITERAL_CODE,          // a multibyte character literal in a character class
  TK_CHAR_CLASS_NEGATION,              // `^` at the beginning of a character class
  TK_CHAR_CLASS_LITERAL_HYPHEN,        // `-` in a character class, which can be a literal
  TK_CHAR_CLASS_RANGE_HYPHEN,          // `-` in a character class, which indicates a range
  TK_CHAR_CLASS_CLOSE,                 // `]`
  TK_CHAR_CLASS_INTERSECTION,          // `&&`
  TK_CHAR_CLASS_DIFFERENCE,            // `--` under `(*class_sets)`
  TK_CHAR_CLASS_SYMMETRIC_DIFFERENCE,  // `~~` under `(*class_sets)`
  TK_POSIX_CHAR_CLASS,                 // e.g., `[:alnum:]`
  TK_STRING_DISJUNCTION_OPEN,          // `\q{` under `(*string_escapes)`

  // Only available in a string disjunction (`\q{...}`), besides
  // `TK_CHAR_CLASS_LITERAL_CODE`, `TK_CODE` and `TK_CHAR_NAME` for the
  // characters, and the escapes of the sets (`TK_CHAR_TYPE`, `TK_CHAR_PROP`
  // and `TK_STRING_DISJUNCTION_OPEN`), which are errors:
  TK_STRING_DISJUNCTION_ALT,    // `|`
  TK_STRING_DISJUNCTION_CLOSE,  // `}`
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
  SWITCH_CASE_FOLD,         // `(*case_fold=full)`, `(*case_fold=simple)`
  SWITCH_CASE_FOLD_LOCALE,  // `(*case_fold_locale=none)`, `tr`, `az`, `lt`, `ascii`
  // An execution setting, only at the head of the pattern: a limit (e.g.,
  // `(*max_parse_depth=10)`, `(*timeout=0.5)`, `(**max_memo_table_size=0)`)
  // or a setting of the implementation without a value (`(**no_backtrack)`).
  SWITCH_SETTING,
  // A setting of the implementation of an unknown name (e.g., `(**foo=1)`; the
  // name is ASCII letters, digits and `_`), only at the head of the pattern,
  // ignored with a warning.
  SWITCH_UNKNOWN_SETTING,
  // A switch given up after an error, when the parser recovers from errors.
  SWITCH_UNDEFINED,
} switch_kind_t;

typedef struct {
  token_type_t type;
  const uint8_t* span_bytes;
  const uint8_t* span_bytes_end;
  union {
    struct {
      const uint8_t* bytes;
      const uint8_t* bytes_end;
    } literal;
    struct {
      uint32_t value;
      // Whether the escape was given up after an error, when the parser
      // recovers from errors (then `value` is no code).
      bool is_given_up;
      const uint8_t* code_bytes;
      const uint8_t* code_bytes_end;
    } code;
    struct {
      bool is_positive;
      nk_char_type_t type;
    } char_type;
    struct {
      bool is_positive;
      nk_pbuf_t name_buf;
      const uint8_t* name_bytes;
      const uint8_t* name_bytes_end;
    } char_prop;
    struct {
      nk_pbuf_t name_buf;
      const uint8_t* name_bytes;
      const uint8_t* name_bytes_end;
    } char_name;
    struct {
      nk_ref_target_kind_t target_kind;
      nk_pbuf_t name_buf;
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
      bool is_extended_mode;                // corresponds to `x`
      bool is_ignore_case;                  // corresponds to `i`
      bool dot_allows_newline;              // corresponds to `m`
      bool char_type_is_ascii_only;         // corresponds to `a`, `d`, `u`
      bool posix_char_class_is_ascii_only;  // corresponds to `a`, `d`, `u`
    } option;
    struct {
      switch_kind_t kind;
      bool is_on;                              // false for `(*name=off)`
      nk_case_fold_mode_t case_fold_mode;      // the value of `(*case_fold=...)`
      nk_case_fold_locale_t case_fold_locale;  // the value of `(*case_fold_locale=...)`
      nk_execution_setting_t setting;          // the setting of `SWITCH_SETTING`
      uint64_t setting_value;                  // the value of a limit (in nanoseconds for `(*timeout=...)`)
    } switch_;
    struct {
      nk_pbuf_t name_buf;
      const uint8_t* name_bytes;  // the name as written (e.g., `a\u0062`)
      const uint8_t* name_bytes_end;
    } named_group;
    struct {
      nk_call_target_kind_t target_kind;
      nk_pbuf_t name_buf;
      uint32_t capture_num;
    } call;
    struct {
      bool is_first;
      bool is_last;
    } literal_hyphen;
    struct {
      bool is_positive;
      nk_posix_char_class_t char_class;
    } posix_char_class;
  } data;
} token_t;

// The states of lexing in a character class.
typedef enum lex_cc_state {
  CC_STATE_BEGIN,
  CC_STATE_BEGIN_AFTER_NEGATION,
  CC_STATE_WAIT_RANGE_BEGIN,
  CC_STATE_HAS_RANGE_BEGIN,
  CC_STATE_WAIT_RANGE_END,
} lex_cc_state_t;

static inline nk_charset_mode_t current_charset_mode(const nk_parser_t* parser) {
  return parser->unicode_consistent ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
}

// The settings of reading characters at the current position.
static inline nk_char_settings_t current_char_settings(const nk_parser_t* parser) {
  return (nk_char_settings_t){
    .is_ignore_case = parser->is_ignore_case,
    .case_fold = parser->case_fold,
    .charset_mode = current_charset_mode(parser),
  };
}

static inline void set_error_span(nk_parser_t* parser, const uint8_t* error_bytes, const uint8_t* error_bytes_end) {
  parser->error_bytes = error_bytes;
  parser->error_bytes_end = error_bytes_end;
}

static inline void set_error_span_to_current(nk_parser_t* parser, const uint8_t* error_bytes) {
  set_error_span(parser, error_bytes, parser->pattern_bytes);
}

// Sets the span of the error to the character at `bytes` (e.g., the `[` of an
// unterminated class).
static inline void set_error_span_to_char_at(nk_parser_t* parser, const uint8_t* bytes) {
  nk_char_t r = nk_scheme_next(parser->scheme, bytes, (size_t)(parser->pattern_bytes_end - bytes));
  set_error_span(parser, bytes, bytes + (r.status == NK_CHAR_VALID ? r.len : 1));
}

// Records a warning. An error in recording it is kept and returned at the
// end of parsing, so that the lexer does not have to handle it everywhere.
static inline void report_warning(
  nk_parser_t* parser,
  nk_warning_t warning,
  const uint8_t* warning_bytes,
  const uint8_t* warning_bytes_end
) {
  nk_error_t err = ink_parser_add_warning(
    parser,
    warning,
    (size_t)(warning_bytes - parser->pattern_bytes_begin),
    (size_t)(warning_bytes_end - warning_bytes)
  );
  if (err != NK_SUCCESS && parser->warnings_error == NK_SUCCESS) {
    parser->warnings_error = err;
  }
}

// Reports `err` (with its span set) that keeps the structure of the pattern
// (e.g., an empty group name). When the parser recovers from the errors, it
// is recorded, and NK_SUCCESS is returned to go on as if the construct were
// right; otherwise `err` is returned, and the parser stops there. So the
// first error is the same whether the parser recovers or not.
static inline nk_error_t recover_from_error(nk_parser_t* parser, nk_error_t err) {
  if (!parser->recovers_errors) {
    return err;
  }
  const uint8_t* bytes = parser->error_bytes != NULL ? parser->error_bytes : parser->pattern_bytes;
  const uint8_t* bytes_end =
    parser->error_bytes_end != NULL && parser->error_bytes_end >= bytes ? parser->error_bytes_end : bytes;
  parser->error_bytes = NULL;
  parser->error_bytes_end = NULL;
  return ink_parser_add_error(parser, err, (size_t)(bytes - parser->pattern_bytes_begin), (size_t)(bytes_end - bytes));
}

// The settings that cannot be written together: memoization needs
// backtracking, which `(**no_backtrack)` takes away.
#define CONFLICTING_SETTINGS \
  ((uint32_t)NK_EXECUTION_SETTING_NO_BACKTRACK | (uint32_t)NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE)

// Reads the setting switch `tok` (`SWITCH_SETTING` or `SWITCH_UNKNOWN_SETTING`)
// in the switches at the head of the pattern (`at_pattern_head`) or of a
// group: writes the setting into the execution settings, which lowers the
// limit of parsing, or warns that an unknown setting of the implementation is
// ignored. A setting switch at the head of a group is misplaced, a setting
// written again is a duplicate, and a setting that cannot be used with one
// written before it is a conflict, found at the second of the two; when the
// parser recovers from the errors, it goes on without the setting.
static inline nk_error_t read_setting_switch(nk_parser_t* parser, const token_t* tok, bool at_pattern_head) {
  nk_error_t err;
  uint32_t setting = (uint32_t)tok->data.switch_.setting;
  uint32_t written = parser->execution_settings.written;
  if (!at_pattern_head) {
    err = NK_ERR_MISPLACED_SWITCH;
  } else if (tok->data.switch_.kind == SWITCH_UNKNOWN_SETTING) {
    report_warning(parser, NK_WARN_UNKNOWN_IMPLEMENTATION_SETTING, tok->span_bytes, tok->span_bytes_end);
    return NK_SUCCESS;
  } else if ((written & setting) != 0) {
    err = NK_ERR_DUPLICATE_EXECUTION_SETTING;
  } else if ((setting & CONFLICTING_SETTINGS) != 0 && (written & CONFLICTING_SETTINGS) != 0) {
    err = NK_ERR_CONFLICTING_EXECUTION_SETTINGS;
  } else {
    ink_parser_write_setting(parser, tok->data.switch_.setting, tok->data.switch_.setting_value);
    return NK_SUCCESS;
  }
  set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
  return recover_from_error(parser, err);
}

// The quantifiers that nest redundantly (e.g., `(?:a?)*`): `?`, `*`, `+`,
// `??`, `*?` and `+?`, or none of them (e.g., `{2}`, `{1,3}`).
typedef enum {
  SIMPLE_QUANTIFIER_NONE,
  SIMPLE_QUANTIFIER_OPTIONAL,            // `?`
  SIMPLE_QUANTIFIER_STAR,                // `*`
  SIMPLE_QUANTIFIER_PLUS,                // `+`
  SIMPLE_QUANTIFIER_RELUCTANT_OPTIONAL,  // `??`
  SIMPLE_QUANTIFIER_RELUCTANT_STAR,      // `*?`
  SIMPLE_QUANTIFIER_RELUCTANT_PLUS,      // `+?`
} simple_quantifier_t;

// The simple quantifier that a quantifier of `min`, `max` (if `has_max`) and
// `type` is; an interval of the same counts is one too (`{0,1}` is `?`). A
// possessive quantifier is none: it is an atomic group around the greedy one
// (`a?+` is `(?>a?)`).
static inline simple_quantifier_t simple_quantifier_of(
  uint32_t min, bool has_max, uint32_t max, nk_quantifier_type_t type) {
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

// Warns of the quantifier `tok` on the simple quantifier `inner` (maybe in
// non-capturing groups, e.g., `a?*`, `(?:a?)*`) if the two nest redundantly:
// most pairs are one quantifier (`(?:a?)*` is `a*`, and `(?:a*)?` is `a*`).
// They are not redundant in the five pairs that try the matches in an order
// that no quantifier does: the inner `?` under `+?`, the inner `+` under
// `??`, and the inner `+?` under `?`, `*` and `+` (e.g., `(?:a+)??` tries the
// empty string first, and then the most `a`s). A possessive `tok` is the
// greedy one in an atomic group (`(?:a?)*+` is `(?>(?:a?)*)`).
static inline void warn_nested_quantifier(nk_parser_t* parser, simple_quantifier_t inner, const token_t* tok) {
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

  // For each inner quantifier, the outer ones that are not redundant (bits).
  static const uint8_t NOT_REDUNDANT[] = {
    [SIMPLE_QUANTIFIER_OPTIONAL] = 1u << SIMPLE_QUANTIFIER_RELUCTANT_PLUS,
    [SIMPLE_QUANTIFIER_PLUS] = 1u << SIMPLE_QUANTIFIER_RELUCTANT_OPTIONAL,
    [SIMPLE_QUANTIFIER_RELUCTANT_PLUS] =
      (1u << SIMPLE_QUANTIFIER_OPTIONAL) | (1u << SIMPLE_QUANTIFIER_STAR) | (1u << SIMPLE_QUANTIFIER_PLUS),
  };
  if ((NOT_REDUNDANT[inner] >> outer) & 1u) {
    return;
  }
  report_warning(parser, NK_WARN_REDUNDANT_NESTED_QUANTIFIER, tok->span_bytes, tok->span_bytes_end);
}

/**
 * Lexes the next token outside a character class into `out_token`. On an
 * error, the place of the error is set (the current position if no other).
 */
nk_error_t ink_lex(nk_parser_t* parser, token_t* out_token);

/**
 * Lexes the next token in a character class, in the state `state`.
 */
nk_error_t ink_lex_in_char_class(nk_parser_t* parser, token_t* out_token, lex_cc_state_t state);

/**
 * Lexes the next token in a string disjunction (`\q{...}`), after `\q{`:
 * `TK_END` at the end of the pattern (it is not closed).
 */
nk_error_t ink_lex_in_string_disjunction(nk_parser_t* parser, token_t* out_token);

/**
 * Lexes the next code (`TK_CODE`) of the braces of `\u{...}` or `\x{...}`
 * whose codes are not all read (`parser->code_escape_brace_bytes` is not
 * `NULL` after a `TK_CODE`), anywhere: under `(*string_escapes)`, the parser
 * reads all the codes of the braces as one string.
 */
nk_error_t ink_lex_code_in_brace(nk_parser_t* parser, token_t* out_token);

#endif  // NARAKU_INTERNAL_LEX_H
