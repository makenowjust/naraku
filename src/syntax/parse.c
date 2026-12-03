#include <naraku_syntax.h>
#include <internal/naraku_arena_internal.h>
#include <internal/naraku_syntax_internal.h>

#include <string.h>  // for memcpy, memcmp, strlen
#include <stdint.h>  // for SIZE_MAX

// The tokens of the lexer.
typedef enum {
  TK_END,
  TK_LITERAL,            // a multibyte character literal
  TK_CODE,               // e.g., `\n`, `\t`, `\xHH`, `\uHHHH`, `\u{...}`
  TK_CHAR_CLASS_OPEN,    // `[`
  TK_CHAR_PROP,          // e.g., `\p{Lu}`, `\P{Lu}`
  TK_CHAR_NAME,          // `\x{...}`
  TK_CHAR_TYPE,          // e.g., `\d`, `\w`, `\s`, `\h`
  TK_DOT,                // `.`
  TK_NEWLINE,            // `\R`
  TK_GRAPHEME_CLUSTER,   // `\X`
  TK_KEEP,               // `\K`
  TK_BACK_REF,           // e.g., `\1`, `\k<name>`, `\k'name'`
  TK_CALL,               // e.g., `\g<name>`, `\g'name'`
  TK_ASSERTION,          // e.g., `^`, `$`, `\b`
  TK_GROUP_OPEN,         // `(`
  TK_OPTION_GROUP_OPEN,  // `(?imxdauSFATLD-imx:`
  TK_OPTION,             // `(?imxdauSFATLD-imx)`
  TK_SWITCH,             // `(*name)`, `(*name=off)`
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
} token_type_t;

typedef enum {
  SWITCH_CLASS_SETS,
  SWITCH_UNICODE_CONSISTENT,
  SWITCH_STRICT_ESCAPES,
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
      nk_fold_flag_t fold_flags;            // corresponds to `S`, `F`, `A`, `T`, `L`, `D`
    } option;
    struct {
      switch_kind_t kind;
      bool is_on;  // false for `(*name=off)`
    } switch_;
    struct {
      nk_pbuf_t name_buf;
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

// Sets the tailoring of the case folding (one of `NK_FOLD_TAILORINGS`): it is
// one value, so it replaces the other one (as Ruby's character types `d`, `a`
// and `u`).
static nk_fold_flag_t with_fold_tailoring(nk_fold_flag_t flags, nk_fold_flag_t tailoring) {
  return (nk_fold_flag_t)((flags & ~(uint32_t)NK_FOLD_TAILORINGS) | tailoring);
}

nk_error_t nk_parser_init(
  const nk_encoding_t* enc,
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_parser_options_t options,
  nk_parser_t* out_parser
) {
  if (!nk_fold_flags_valid(options.fold_flags)) {
    return NK_ERR_INVALID_FOLD_FLAGS;
  }
  out_parser->enc = enc;
  out_parser->pattern_bytes_begin = pattern_bytes;
  out_parser->pattern_bytes_end = pattern_bytes_end;

  out_parser->limits = options.limits;
  ink_arena_init(&out_parser->arena, options.limits.max_parse_arena_size);

  out_parser->pattern_bytes = pattern_bytes;

  out_parser->is_extended_mode = options.is_extended_mode;
  out_parser->is_ignore_case = options.is_ignore_case;
  out_parser->dot_allows_newline = options.dot_allows_newline;
  out_parser->char_type_is_ascii_only = options.char_type_is_ascii_only;
  out_parser->posix_char_class_is_ascii_only = options.posix_char_class_is_ascii_only;
  out_parser->fold_flags = options.fold_flags;
  out_parser->class_sets = options.class_sets;
  out_parser->unicode_consistent = options.unicode_consistent;
  out_parser->strict_escapes = options.strict_escapes;

  out_parser->in_unicode_escape_brace = false;
  out_parser->num_capture_groups = 0;
  out_parser->parse_depth = 0;
  out_parser->lookbehind_depth = 0;
  out_parser->has_named_captures = false;
  out_parser->capture_entries = NULL;
  out_parser->capture_entries_len = 0;
  out_parser->capture_entries_cap = 0;
  out_parser->capture_names_map = NULL;

  out_parser->warnings = NULL;
  out_parser->warnings_len = 0;
  out_parser->warnings_cap = 0;
  out_parser->warnings_error = NK_SUCCESS;

  out_parser->error_bytes = NULL;
  out_parser->error_bytes_end = NULL;

  return NK_SUCCESS;
}

nk_error_t ink_parser_add_warning(nk_parser_t* parser, nk_warning_t warning, size_t offset, size_t length) {
  if (parser->warnings_len >= parser->warnings_cap) {
    size_t new_cap = parser->warnings_cap == 0 ? 4 : parser->warnings_cap * 2;
    if (new_cap > SIZE_MAX / sizeof(nk_parser_warning_t)) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    nk_error_t err = ink_arena_grow(
      &parser->arena,
      (void**)&parser->warnings,
      parser->warnings_cap * sizeof(nk_parser_warning_t),
      new_cap * sizeof(nk_parser_warning_t)
    );
    if (err != NK_SUCCESS) {
      return err;
    }
    parser->warnings_cap = new_cap;
  }

  parser->warnings[parser->warnings_len++] = (nk_parser_warning_t){
    .warning = warning,
    .offset = offset,
    .length = length,
  };
  return NK_SUCCESS;
}

const nk_parser_warning_t* nk_parser_warnings(const nk_parser_t* parser, size_t* out_len) {
  *out_len = parser->warnings_len;
  return parser->warnings;
}

void nk_parser_free(nk_parser_t* parser) {
  ink_arena_free(&parser->arena);
  parser->capture_entries = NULL;
  parser->capture_entries_len = 0;
  parser->capture_entries_cap = 0;
  parser->capture_names_map = NULL;
}

// ==========================================================================
//
// Lexer implementation:
//
// ==========================================================================

static inline bool is_decimal_digit(uint32_t code) {
  return '0' <= code && code <= '9';
}

static inline bool is_hexdecimal_digit(uint32_t code) {
  return ('0' <= code && code <= '9') || ('A' <= code && code <= 'F') || ('a' <= code && code <= 'f');
}

static inline bool is_octal_digit(uint32_t code) {
  return '0' <= code && code <= '7';
}

static inline bool is_ascii_printable(uint32_t code) {
  return ('\t' <= code && code <= '\r') || (' ' <= code && code <= '~');
}

/**
 * Peeks at the next Unicode code point in the pattern buffer.
 *
 * This function defensively checks for end-of-pattern, but callers should still
 * check bounds and return context-specific errors when needed.
 */
static inline nk_error_t peek(nk_parser_t* parser, int8_t* out_width, uint32_t* out_code) {
  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    return NK_ERR_UNEXPECTED_END_OF_PATTERN;
  }

  nk_char_t r = nk_scheme_next(
    parser->enc->scheme,
    parser->pattern_bytes,
    (size_t)(parser->pattern_bytes_end - parser->pattern_bytes)
  );
  if (r.status == NK_CHAR_INVALID) {
    return NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN;
  }
  if (r.status == NK_CHAR_INCOMPLETE) {
    return NK_ERR_INCOMPLETE_BYTE_SEQUENCE;
  }

  *out_width = (int8_t)r.len;
  *out_code = r.code;
  return NK_SUCCESS;
}

/**
 * Consumes the next Unicode code point in the pattern buffer.
 *
 * Note that this function assumes that the parser does not reach the end of
 * the pattern bytes. The caller should check that
 * `parser->pattern_bytes < parser->pattern_bytes_end` before calling this function.
 */
static inline nk_error_t consume(nk_parser_t* parser, int8_t* out_width, uint32_t* out_code) {
  nk_error_t err = peek(parser, out_width, out_code);
  if (err != NK_SUCCESS) {
    return err;
  }

  parser->pattern_bytes += *out_width;
  return NK_SUCCESS;
}

static inline nk_charset_mode_t current_charset_mode(const nk_parser_t* parser) {
  return parser->unicode_consistent ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
}

// The settings of reading characters at the current position.
static inline nk_char_settings_t current_char_settings(const nk_parser_t* parser) {
  return (nk_char_settings_t){
    .is_ignore_case = parser->is_ignore_case,
    .fold_flags = parser->fold_flags,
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

static inline void consume_contiguous_hex_digits(nk_parser_t* parser) {
  while (parser->pattern_bytes < parser->pattern_bytes_end) {
    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS || !is_hexdecimal_digit(code)) {
      return;
    }
    parser->pattern_bytes += width;
  }
}

static nk_error_t
lex_decimal_number(nk_parser_t* parser, uint32_t* out_value, uint32_t max_value, nk_error_t overflow_error) {
  *out_value = 0;
  const uint8_t* num_begin = parser->pattern_bytes;

  while (parser->pattern_bytes < parser->pattern_bytes_end) {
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
        parser->error_bytes = num_begin;
        parser->error_bytes_end = parser->pattern_bytes + width;
      }
      return overflow_error;
    }

    *out_value = *out_value * 10 + digit_value;
    parser->pattern_bytes += width;
  }

  return NK_SUCCESS;
}

static nk_error_t lex_bounded_quantifier(
  nk_parser_t* parser,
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

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    return NK_SUCCESS;  // incomplete quantifier
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  bool has_explicit_min = false;
  if ('0' <= code && code <= '9') {
    nk_error_t err = lex_decimal_number(
      parser,
      out_min,
      parser->limits.range_quantifier_max_repetition,
      NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER
    );
    if (err != NK_SUCCESS) {
      return err;
    }
    has_explicit_min = true;

    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      return NK_SUCCESS;  // incomplete quantifier
    }

    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
  } else if (code == ',') {
    *out_min = 0;
  } else {
    return NK_SUCCESS;  // incomplete quantifier
  }

  if (code == ',') {                 // `{n,}` or `{n,m}`
    parser->pattern_bytes += width;  // consume `,`

    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      return NK_SUCCESS;  // incomplete quantifier
    }

    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if ('0' <= code && code <= '9') {
      nk_error_t err = lex_decimal_number(
        parser,
        out_max,
        parser->limits.range_quantifier_max_repetition,
        NK_ERR_TOO_LARGE_NUMBER_IN_QUANTIFIER
      );
      if (err != NK_SUCCESS) {
        return err;
      }
      *out_has_max = true;

      if (parser->pattern_bytes >= parser->pattern_bytes_end) {
        return NK_SUCCESS;  // incomplete quantifier
      }

      err = peek(parser, &width, &code);
      if (err != NK_SUCCESS) {
        return err;
      }
    } else {
      if (!has_explicit_min) {
        return NK_SUCCESS;  // incomplete_quantifier
      }
      *out_has_max = false;
    }
  } else {  // `{n}`
    if (!has_explicit_min) {
      return NK_SUCCESS;  // incomplete quantifier
    }
    *out_allows_reluctant = false;
    *out_has_max = true;
    *out_max = *out_min;
  }

  if (code != '}') {
    return NK_SUCCESS;  // incomplete quantifier, read as literal characters (e.g., `a{2,1x`)
  }

  parser->pattern_bytes += width;  // consume `}`

  // The order of the numbers is checked only for a complete quantifier.
  if (*out_has_max && *out_min > *out_max) {
    set_error_span_to_current(parser, quantifier_begin);
    return NK_ERR_NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER;
  }

  *out_is_incomplete = false;
  return NK_SUCCESS;
}

static nk_error_t lex_quantifier_type(nk_parser_t* parser, nk_quantifier_type_t* out_type, bool allows_reluctant) {
  *out_type = NK_QUANTIFIER_TYPE_GREEDY;

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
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
    parser->pattern_bytes += width;
  } else if (code == '+') {
    *out_type = NK_QUANTIFIER_TYPE_POSSESSIVE;
    parser->pattern_bytes += width;
  }

  return NK_SUCCESS;
}

static nk_error_t lex_hexdecimal_number(
  nk_parser_t* parser,
  uint32_t* out_code,
  int min_digits,
  int max_digits,
  nk_error_t incomplete_error
) {
  *out_code = 0;
  int digits = 0;

  while (parser->pattern_bytes < parser->pattern_bytes_end && digits < max_digits) {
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
    parser->pattern_bytes += width;
    digits++;
  }

  if (digits < min_digits) {
    return incomplete_error;
  }

  return NK_SUCCESS;
}

static inline void skip_whitespace_in_unicode_brace(nk_parser_t* parser) {
  while (parser->pattern_bytes < parser->pattern_bytes_end) {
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

    parser->pattern_bytes += width;  // consume the whitespace character
  }
}

static nk_error_t lex_unicode_escape(
  nk_parser_t* parser,
  const uint8_t* escape_bytes,
  uint32_t* out_code,
  bool* out_is_unclosed_brace,
  const uint8_t** out_code_bytes,
  const uint8_t** out_code_bytes_end
) {
  *out_code = 0;
  *out_is_unclosed_brace = false;
  *out_code_bytes = NULL;
  *out_code_bytes_end = NULL;

  if ((nk_scheme_info(parser->enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) == 0) {
    set_error_span_to_current(parser, escape_bytes);
    return NK_ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING;
  }

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    set_error_span_to_current(parser, escape_bytes);
    return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (is_hexdecimal_digit(code)) {
    const uint8_t* codepoint_begin = parser->pattern_bytes;
    nk_error_t err = lex_hexdecimal_number(parser, out_code, 4, 4, NK_ERR_INCOMPLETE_UNICODE_ESCAPE);
    if (err != NK_SUCCESS) {
      if (err == NK_ERR_INCOMPLETE_UNICODE_ESCAPE) {
        set_error_span_to_current(parser, escape_bytes);
      }
      return err;
    }

    *out_code_bytes = codepoint_begin;
    *out_code_bytes_end = parser->pattern_bytes;

    return NK_SUCCESS;
  } else if (code == '{') {
    *out_is_unclosed_brace = true;
    parser->pattern_bytes += width;  // consume `{`
    skip_whitespace_in_unicode_brace(parser);

    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (code == '}') {
      set_error_span(parser, escape_bytes, parser->pattern_bytes + width);
      return NK_ERR_EMPTY_UNICODE_ESCAPE_BRACE;
    }

    const uint8_t* codepoint_begin = parser->pattern_bytes;
    err = lex_hexdecimal_number(parser, out_code, 1, 6, NK_ERR_INVALID_UNICODE_ESCAPE);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
    }

    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (is_hexdecimal_digit(code)) {
      consume_contiguous_hex_digits(parser);
      set_error_span_to_current(parser, codepoint_begin);
      return NK_ERR_CODE_POINT_OUT_OF_RANGE;
    }

    *out_code_bytes = codepoint_begin;
    *out_code_bytes_end = parser->pattern_bytes;

    skip_whitespace_in_unicode_brace(parser);
    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
    }

    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (code == '}') {
      parser->pattern_bytes += width;  // consume `}`
      *out_is_unclosed_brace = false;
    }

    return NK_SUCCESS;
  }

  set_error_span_to_current(parser, escape_bytes);
  return NK_ERR_INCOMPLETE_UNICODE_ESCAPE;
}

static nk_error_t lex_unicode_escape_in_brace(
  nk_parser_t* parser,
  uint32_t* out_code,
  bool* out_is_unclosed_brace,
  const uint8_t** out_code_bytes,
  const uint8_t** out_code_bytes_end
) {
  *out_code = 0;
  *out_is_unclosed_brace = true;
  *out_code_bytes = NULL;
  *out_code_bytes_end = NULL;

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
  }

  int8_t width;
  uint32_t code;
  nk_error_t err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (code == '}') {
    set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
    return NK_ERR_EMPTY_UNICODE_ESCAPE_BRACE;
  }

  const uint8_t* codepoint_begin = parser->pattern_bytes;
  err = lex_hexdecimal_number(parser, out_code, 1, 6, NK_ERR_INVALID_UNICODE_ESCAPE);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
  }

  err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (is_hexdecimal_digit(code)) {
    consume_contiguous_hex_digits(parser);
    set_error_span_to_current(parser, codepoint_begin);
    return NK_ERR_CODE_POINT_OUT_OF_RANGE;
  }
  *out_code_bytes = codepoint_begin;
  *out_code_bytes_end = parser->pattern_bytes;

  skip_whitespace_in_unicode_brace(parser);

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
  }

  err = peek(parser, &width, &code);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (code == '}') {
    parser->pattern_bytes += width;  // consume `}`
    *out_is_unclosed_brace = false;
  }

  return NK_SUCCESS;
}

static nk_error_t
lex_octal_number(nk_parser_t* parser, uint32_t* out_code, int max_digits, nk_error_t incomplete_error) {
  *out_code = 0;
  int digits = 0;

  while (parser->pattern_bytes < parser->pattern_bytes_end && digits < max_digits) {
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
    parser->pattern_bytes += width;
    digits++;
  }

  if (digits == 0) {
    return incomplete_error;
  }

  return NK_SUCCESS;
}

static nk_error_t lex_escape_single_byte(nk_parser_t* parser, const uint8_t* escape_bytes, uint8_t* out_byte) {
  bool retry = true;
  bool control_prefix = false;
  bool meta_prefix = false;

  while (retry) {
    retry = false;

    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      set_error_span_to_current(parser, escape_bytes);
      return NK_ERR_INCOMPLETE_ESCAPE;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    switch (code) {
      case '\\':
        parser->pattern_bytes += width;  // consume `\`
        *out_byte = '\\';
        break;
      case 'n':
        parser->pattern_bytes += width;  // consume `n`
        *out_byte = '\n';
        break;
      case 't':
        parser->pattern_bytes += width;  // consume `t`
        *out_byte = '\t';
        break;
      case 'r':
        parser->pattern_bytes += width;  // consume `r`
        *out_byte = '\r';
        break;
      case 'f':
        parser->pattern_bytes += width;  // consume `f`
        *out_byte = '\f';
        break;
      case 'v':
        parser->pattern_bytes += width;  // consume `v`
        *out_byte = '\v';
        break;
      case 'a':
        parser->pattern_bytes += width;  // consume `a`
        *out_byte = '\a';
        break;
      case 'e':
        parser->pattern_bytes += width;  // consume `e`
        *out_byte = '\x1B';
        break;
      case 'b':
        parser->pattern_bytes += width;  // consume `b`
        *out_byte = '\b';
        break;
      case 's':
        parser->pattern_bytes += width;  // consume `s`
        *out_byte = ' ';
        break;

      case 'x':
      {
        parser->pattern_bytes += width;  // consume `x`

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
        if (octal_code > 0xFF) {  // e.g., `\400`: not a byte
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INVALID_ESCAPE;
        }
        *out_byte = (uint8_t)octal_code;
        break;
      }

      case 'M':
      {
        parser->pattern_bytes += width;  // consume `M`
        if (meta_prefix) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_DUPLICATE_META_ESCAPE;
        }
        meta_prefix = true;
        if (parser->pattern_bytes >= parser->pattern_bytes_end) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INCOMPLETE_META_ESCAPE;
        }

        int8_t width;
        uint32_t code;
        nk_error_t err = consume(parser, &width, &code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (code != '-' || parser->pattern_bytes >= parser->pattern_bytes_end) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_INCOMPLETE_META_ESCAPE;
        }

        err = consume(parser, &width, &code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (code == '\\') {
          retry = true;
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
        parser->pattern_bytes += width;  // consume `c` or `C`
        if (control_prefix) {
          set_error_span_to_current(parser, escape_bytes);
          return NK_ERR_DUPLICATE_CONTROL_ESCAPE;
        }
        control_prefix = true;

        if (parser->pattern_bytes >= parser->pattern_bytes_end) {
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
          if (code != '-' || parser->pattern_bytes >= parser->pattern_bytes_end) {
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

      case '\r':
      {
        if (parser->pattern_bytes < parser->pattern_bytes_end) {
          int8_t next_width;
          uint32_t next_code;
          nk_error_t err = peek(parser, &next_width, &next_code);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (next_code == '\n') {
            code = '\n';
          }
        }
        NARAKU_FALLTHROUGH;
      }

      default:
        if (!is_ascii_printable(code)) {
          set_error_span(parser, escape_bytes, parser->pattern_bytes + width);
          return NK_ERR_INVALID_ESCAPE;
        }

        parser->pattern_bytes += width;
        *out_byte = (uint8_t)code;
        break;
    }
  }

  if (control_prefix) {
    *out_byte &= 0x1F;
  }
  if (meta_prefix) {
    *out_byte |= 0x80;
  }

  return NK_SUCCESS;
}

static nk_error_t lex_escape_bytes(nk_parser_t* parser, const uint8_t* escape_bytes, uint32_t* out_code) {
  uint8_t first_byte;
  nk_error_t err = lex_escape_single_byte(parser, escape_bytes, &first_byte);
  if (err != NK_SUCCESS) {
    return err;
  }

  uint8_t bytes[NK_SCHEME_MAX_CHAR_LEN];
  bytes[0] = first_byte;

  nk_char_t r = nk_scheme_next(parser->enc->scheme, bytes, 1);
  if (r.status == NK_CHAR_INVALID) {
    set_error_span_to_current(parser, escape_bytes);
    return NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE;
  }

  if (r.status == NK_CHAR_VALID) {
    *out_code = r.code;
    return NK_SUCCESS;
  }

  int remaining_width = r.missing;
  for (int i = 1; i <= remaining_width; i++) {
    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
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
    const uint8_t* continued_escape_bytes = parser->pattern_bytes;
    parser->pattern_bytes += backslash_width;  // consume `\`

    err = lex_escape_single_byte(parser, continued_escape_bytes, &bytes[i]);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  r = nk_scheme_next(parser->enc->scheme, bytes, (size_t)(1 + remaining_width));
  if (r.status != NK_CHAR_VALID || r.len != 1 + remaining_width) {
    set_error_span_to_current(parser, escape_bytes);
    return NK_ERR_INVALID_ESCAPED_BYTE_SEQUENCE;
  }

  *out_code = r.code;
  return NK_SUCCESS;
}

/**
 * Lexes a name up to `terminator` (not consumed), or up to `limit` if it is
 * not `NULL`. Escapes in the name are interpreted.
 */
static nk_error_t lex_name(
  nk_parser_t* parser,
  uint32_t terminator,
  const uint8_t* limit,
  nk_pbuf_t* out_name_buf,
  nk_error_t unterminated_error
) {
  out_name_buf->type = NK_PBUF_VIEW;
  out_name_buf->bytes = out_name_buf->bytes_end = parser->pattern_bytes;

  while (parser->pattern_bytes < parser->pattern_bytes_end) {
    if (limit != NULL && parser->pattern_bytes >= limit) {
      return NK_SUCCESS;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (code == terminator) {
      parser->pattern_bytes -= width;  // put back the terminator
      return NK_SUCCESS;
    }

    if (code == '\\') {
      const uint8_t* escape_bytes = parser->pattern_bytes - width;
      int8_t width;
      uint32_t code;
      nk_error_t err = peek(parser, &width, &code);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (code == 'u') {
        parser->pattern_bytes += width;  // consume `u`

        uint32_t code;
        bool u_is_unclosed_brace;
        const uint8_t* code_bytes;
        const uint8_t* code_bytes_end;
        nk_error_t err =
          lex_unicode_escape(parser, escape_bytes, &code, &u_is_unclosed_brace, &code_bytes, &code_bytes_end);
        if (err != NK_SUCCESS) {
          return err;
        }

        while (true) {
          nk_error_t err = ink_pbuf_append_code(&parser->arena, out_name_buf, parser->enc, code);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (!u_is_unclosed_brace) {
            break;
          }

          const uint8_t* code_bytes;
          const uint8_t* code_bytes_end;
          err = lex_unicode_escape_in_brace(parser, &code, &u_is_unclosed_brace, &code_bytes, &code_bytes_end);
          if (err != NK_SUCCESS) {
            return err;
          }
        }

        continue;
      }

      err = lex_escape_bytes(parser, escape_bytes, &code);
      if (err != NK_SUCCESS) {
        return err;
      }

      err = ink_pbuf_append_code(&parser->arena, out_name_buf, parser->enc, code);
      if (err != NK_SUCCESS) {
        return err;
      }

      continue;
    }

    nk_pbuf_t literal_pbuf = {
      .type = NK_PBUF_VIEW,
      .bytes = parser->pattern_bytes - width,
      .bytes_end = parser->pattern_bytes
    };
    err = ink_pbuf_append(&parser->arena, out_name_buf, &literal_pbuf);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  return unterminated_error;
}

static nk_error_t lex_capture_num_or_name(
  nk_parser_t* parser,
  uint32_t terminator,
  const uint8_t* limit,
  uint32_t* out_num,
  bool* out_has_name,
  nk_pbuf_t* out_name_buf,
  nk_error_t unterminated_error
) {
  *out_has_name = true;

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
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
  const uint8_t* num_begin = parser->pattern_bytes;
  if (is_decimal_digit(code)) {
    *out_has_name = false;
  } else if (code == '-') {
    sign = -1;
    num_begin = parser->pattern_bytes;
    parser->pattern_bytes += width;  // consume `-`

    err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (!is_decimal_digit(code)) {
      set_error_span(parser, num_begin, parser->pattern_bytes + width);
      return NK_ERR_INVALID_GROUP_NAME;
    }

    *out_has_name = false;
  } else if (code == '+') {
    // `+n` is a relative number to a group after this position (e.g.,
    // `\g<+1>`). `+` followed by a non-digit begins a name.
    const uint8_t* plus_bytes = parser->pattern_bytes;
    parser->pattern_bytes += width;  // consume `+`

    int8_t next_width = 0;
    uint32_t next_code = 0;
    if (parser->pattern_bytes < parser->pattern_bytes_end) {
      err = peek(parser, &next_width, &next_code);
      if (err != NK_SUCCESS) {
        return err;
      }
    }

    if (parser->pattern_bytes < parser->pattern_bytes_end && is_decimal_digit(next_code)) {
      num_begin = plus_bytes;
      *out_has_name = false;
      is_forward_relative = true;
    } else {
      parser->pattern_bytes = plus_bytes;  // put back `+` as a part of the name
    }
  }

  if (*out_has_name) {
    nk_error_t err = lex_name(parser, terminator, limit, out_name_buf, unterminated_error);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (out_name_buf->bytes >= out_name_buf->bytes_end) {
      return NK_ERR_EMPTY_GROUP_NAME;
    }

    return NK_SUCCESS;
  }

  uint32_t num;
  err = lex_decimal_number(parser, &num, parser->limits.back_ref_max_num, NK_ERR_TOO_LARGE_CAPTURE_NUMBER);
  if (err != NK_SUCCESS) {
    return err;
  }

  if ((is_forward_relative || sign < 0) && num == 0) {
    // A relative number must not be zero (e.g., `\g<+0>`, `\k<-0>`).
    set_error_span_to_current(parser, num_begin);
    return NK_ERR_INVALID_GROUP_NAME;
  }

  if (is_forward_relative) {
    // The `num`-th group opened after this position. Whether the group
    // exists is checked when the references are resolved.
    if ((uint64_t)parser->num_capture_groups + num > parser->limits.back_ref_max_num) {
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
      return NK_ERR_CAPTURE_NUMBER_OUT_OF_RANGE;
    }

    *out_num = (uint32_t)((int32_t)parser->num_capture_groups + 1 + num_or_relative_num);
  }

  return NK_SUCCESS;
}

/**
 * Finds where the depth (`+n` or `-n` at the end, e.g., `\k<name+0>`) begins
 * in a reference up to `terminator`, without consuming anything. Returns
 * `NULL` if there is no depth: a sign is a depth only when it is not escaped,
 * is followed only by digits up to the terminator, and is not at the
 * beginning (`\k<-1>` is a relative number).
 */
static const uint8_t* find_depth_suffix(nk_parser_t* parser, uint32_t terminator) {
  const uint8_t* begin = parser->pattern_bytes;
  const uint8_t* bytes = begin;
  const uint8_t* sign_bytes = NULL;
  bool has_digits_after_sign = false;

  while (bytes < parser->pattern_bytes_end) {
    nk_char_t r = nk_scheme_next(parser->enc->scheme, bytes, (size_t)(parser->pattern_bytes_end - bytes));
    if (r.status != NK_CHAR_VALID) {
      return NULL;
    }

    if (r.code == terminator) {
      return sign_bytes != NULL && has_digits_after_sign && sign_bytes != begin ? sign_bytes : NULL;
    }

    if (r.code == '\\') {
      // An escaped character is a part of the name.
      bytes += r.len;
      if (bytes < parser->pattern_bytes_end) {
        nk_char_t next = nk_scheme_next(parser->enc->scheme, bytes, (size_t)(parser->pattern_bytes_end - bytes));
        if (next.status != NK_CHAR_VALID) {
          return NULL;
        }
        bytes += next.len;
      }
      sign_bytes = NULL;
      continue;
    }

    if (r.code == '+' || r.code == '-') {
      sign_bytes = bytes;
      has_digits_after_sign = false;
    } else if (is_decimal_digit(r.code)) {
      has_digits_after_sign = true;
    } else {
      sign_bytes = NULL;
    }
    bytes += r.len;
  }

  return NULL;
}

static nk_error_t lex_capture_num_or_name_with_depth(
  nk_parser_t* parser,
  uint32_t terminator,
  uint32_t* out_num,
  bool* out_has_name,
  nk_pbuf_t* out_name_buf,
  bool* out_has_depth,
  int32_t* out_depth,
  nk_error_t unterminated_error
) {
  *out_has_depth = false;

  // The depth is only the sign and the digits at the end; any other `+` or
  // `-` is a part of the name (e.g., `\k<dec-octet>`).
  const uint8_t* depth_begin = find_depth_suffix(parser, terminator);

  nk_error_t err =
    lex_capture_num_or_name(parser, terminator, depth_begin, out_num, out_has_name, out_name_buf, unterminated_error);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (depth_begin == NULL || parser->pattern_bytes != depth_begin) {
    return NK_SUCCESS;
  }

  int8_t width;
  uint32_t code;
  err = consume(parser, &width, &code);  // consume `+` or `-`
  if (err != NK_SUCCESS) {
    return err;
  }
  int sign = code == '+' ? 1 : -1;

  uint32_t depth;
  err = lex_decimal_number(parser, &depth, parser->limits.max_capture_depth, NK_ERR_TOO_LARGE_CAPTURE_DEPTH);
  if (err != NK_SUCCESS) {
    return err;
  }

  *out_has_depth = true;
  *out_depth = sign * (int32_t)depth;
  return NK_SUCCESS;
}

static nk_error_t lex_pending_unicode_escape_in_brace(nk_parser_t* parser, token_t* out_token, bool* out_is_handled) {
  *out_is_handled = false;

  if (!parser->in_unicode_escape_brace) {
    return NK_SUCCESS;
  }

  uint32_t code;
  bool is_unclosed_brace;
  const uint8_t* code_bytes;
  const uint8_t* code_bytes_end;
  nk_error_t err = lex_unicode_escape_in_brace(parser, &code, &is_unclosed_brace, &code_bytes, &code_bytes_end);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (!is_unclosed_brace) {
    parser->in_unicode_escape_brace = false;
  }

  out_token->type = TK_CODE;
  out_token->data.code.value = code;
  out_token->data.code.code_bytes = code_bytes;
  out_token->data.code.code_bytes_end = code_bytes_end;
  *out_is_handled = true;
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
 * Lexes an escape of an ASCII letter or digit that has no meaning (e.g., `\i`,
 * `\o`, `\pL`, `\ka`, `\80`, `[\R]`), after the letter `code`: the letter itself
 * with a warning, or an error under `(*strict_escapes)`. The letters are kept
 * for new escapes.
 */
static nk_error_t lex_unknown_escape(nk_parser_t* parser, uint32_t code, token_t* out_token) {
  if (parser->strict_escapes) {
    set_error_span_to_current(parser, out_token->span_bytes);
    return NK_ERR_UNKNOWN_ESCAPE;
  }

  report_warning(parser, NK_WARN_UNKNOWN_ESCAPE, out_token->span_bytes, parser->pattern_bytes);
  out_token->type = TK_CODE;
  out_token->data.code.value = code;
  out_token->data.code.code_bytes = out_token->span_bytes;
  out_token->data.code.code_bytes_end = parser->pattern_bytes;
  return NK_SUCCESS;
}

static inline bool is_ascii_alnum(uint32_t code) {
  return ('0' <= code && code <= '9') || ('A' <= code && code <= 'Z') || ('a' <= code && code <= 'z');
}

static nk_error_t lex_char_prop_escape(nk_parser_t* parser, uint32_t code, token_t* out_token) {
  bool is_positive = code == 'p';

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    return lex_unknown_escape(parser, code, out_token);
  }

  int8_t brace_width;
  uint32_t brace_code;
  nk_error_t err = peek(parser, &brace_width, &brace_code);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (brace_code != '{') {
    return lex_unknown_escape(parser, code, out_token);
  }

  parser->pattern_bytes += brace_width;  // consume `{`
  const uint8_t* name_bytes_for_error_report = parser->pattern_bytes;

  if (parser->pattern_bytes < parser->pattern_bytes_end) {
    int8_t negation_width;
    uint32_t negation_code;
    nk_error_t err = peek(parser, &negation_width, &negation_code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (negation_code == '^') {
      is_positive = !is_positive;
      parser->pattern_bytes += negation_width;  // consume `^`
      name_bytes_for_error_report = parser->pattern_bytes;
    }
  }

  nk_pbuf_t name_buf;
  err = lex_name(parser, '}', NULL, &name_buf, NK_ERR_UNCLOSED_CHAR_PROP_ESCAPE_BRACE);
  if (err != NK_SUCCESS) {
    if (err == NK_ERR_UNCLOSED_CHAR_PROP_ESCAPE_BRACE) {
      set_error_span_to_current(parser, out_token->span_bytes);
    }
    return err;
  }

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    set_error_span_to_current(parser, out_token->span_bytes);
    return NK_ERR_UNCLOSED_CHAR_PROP_ESCAPE_BRACE;
  }

  if (name_buf.bytes >= name_buf.bytes_end) {
    set_error_span_to_current(parser, out_token->span_bytes);
    return NK_ERR_EMPTY_CHAR_PROP_NAME;
  }

  err = consume(parser, &brace_width, &brace_code);
  if (err != NK_SUCCESS) {
    return err;
  }

  if (brace_code != '}') {
    set_error_span_to_current(parser, out_token->span_bytes);
    return NK_ERR_UNCLOSED_CHAR_PROP_ESCAPE_BRACE;
  }

  // The name is resolved by `nk_parser_postprocess`.
  out_token->type = TK_CHAR_PROP;
  out_token->data.char_prop.is_positive = is_positive;
  out_token->data.char_prop.name_buf = name_buf;
  out_token->data.char_prop.name_bytes = name_bytes_for_error_report;
  out_token->data.char_prop.name_bytes_end = parser->pattern_bytes - brace_width;  // point to `}`
  return NK_SUCCESS;
}

/**
 * Lexes the name of a character `\x{...}` (e.g., `\x{LATIN SMALL LETTER A}`),
 * after `\x{`. The name is a name, never a hexadecimal code (some names are
 * hexadecimal digits, e.g., `BED`); spaces are a part of it, also under `x`.
 * The name is looked up by `nk_parser_postprocess`.
 */
static nk_error_t lex_char_name_escape(nk_parser_t* parser, token_t* out_token) {
  const uint8_t* name_bytes = parser->pattern_bytes;

  nk_pbuf_t name_buf;
  nk_error_t err = lex_name(parser, '}', NULL, &name_buf, NK_ERR_INCOMPLETE_CHAR_NAME);
  if (err != NK_SUCCESS) {
    if (err == NK_ERR_INCOMPLETE_CHAR_NAME) {
      set_error_span_to_current(parser, out_token->span_bytes);
    }
    return err;
  }

  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
    set_error_span_to_current(parser, out_token->span_bytes);
    return NK_ERR_INCOMPLETE_CHAR_NAME;
  }

  const uint8_t* name_bytes_end = parser->pattern_bytes;
  if (name_buf.bytes >= name_buf.bytes_end) {
    set_error_span_to_current(parser, out_token->span_bytes);
    return NK_ERR_EMPTY_CHAR_NAME;
  }

  int8_t brace_width;
  uint32_t brace_code;
  err = consume(parser, &brace_width, &brace_code);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (brace_code != '}') {
    set_error_span_to_current(parser, out_token->span_bytes);
    return NK_ERR_INCOMPLETE_CHAR_NAME;
  }

  out_token->type = TK_CHAR_NAME;
  out_token->data.char_name.name_buf = name_buf;
  out_token->data.char_name.name_bytes = name_bytes;
  out_token->data.char_name.name_bytes_end = name_bytes_end;
  return NK_SUCCESS;
}

static nk_error_t lex_common_escape(
  nk_parser_t* parser,
  const uint8_t* escape_bytes,
  int8_t width,
  uint32_t code,
  bool* out_retry,
  bool* out_is_handled,
  token_t* out_token
) {
  *out_retry = false;
  *out_is_handled = false;

  switch (code) {
    case 'u':
    {
      uint32_t escaped_code;
      bool is_unclosed_brace;
      const uint8_t* code_bytes;
      const uint8_t* code_bytes_end;
      nk_error_t err =
        lex_unicode_escape(parser, escape_bytes, &escaped_code, &is_unclosed_brace, &code_bytes, &code_bytes_end);
      if (err != NK_SUCCESS) {
        return err;
      }

      parser->in_unicode_escape_brace = is_unclosed_brace;
      out_token->type = TK_CODE;
      out_token->data.code.value = escaped_code;
      out_token->data.code.code_bytes = code_bytes;
      out_token->data.code.code_bytes_end = code_bytes_end;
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
    case '\\':
    case 'n':
    case 't':
    case 'r':
    case 'f':
    case 'v':
    case 'a':
    case 'e':
    case 'b':  // reaches here only in a character class (e.g., `[\b]` is a backspace)
    {
      parser->pattern_bytes -= width;

      uint32_t escaped_code;
      nk_error_t err = lex_escape_bytes(parser, escape_bytes, &escaped_code);
      if (err != NK_SUCCESS) {
        return err;
      }

      out_token->type = TK_CODE;
      out_token->data.code.value = escaped_code;
      out_token->data.code.code_bytes = out_token->span_bytes;
      out_token->data.code.code_bytes_end = parser->pattern_bytes;
      *out_is_handled = true;
      return NK_SUCCESS;
    }

    case '\r':
    {
      if (parser->pattern_bytes < parser->pattern_bytes_end) {
        int8_t next_width;
        uint32_t next_code;
        nk_error_t err = peek(parser, &next_width, &next_code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (next_code == '\n') {
          parser->pattern_bytes += next_width;  // consume `\n` if it's CRLF
          *out_retry = true;
          *out_is_handled = true;
          return NK_SUCCESS;
        }
      }

      out_token->type = TK_CODE;
      out_token->data.code.value = '\r';
      out_token->data.code.code_bytes = out_token->span_bytes;
      out_token->data.code.code_bytes_end = parser->pattern_bytes;
      *out_is_handled = true;
      return NK_SUCCESS;
    }

    case '\n':
      *out_retry = true;
      *out_is_handled = true;
      return NK_SUCCESS;

    default:
      return NK_SUCCESS;
  }
}

static nk_error_t lex_escaped_token_common(
  nk_parser_t* parser,
  const uint8_t* escape_bytes,
  int8_t width,
  uint32_t code,
  bool* out_retry,
  token_t* out_token
) {
  *out_retry = false;

  if (lex_escaped_char_type(code, out_token)) {
    return NK_SUCCESS;
  }

  if (code == 'p' || code == 'P') {
    return lex_char_prop_escape(parser, code, out_token);
  }

  if (code == 'x' && parser->pattern_bytes < parser->pattern_bytes_end) {
    int8_t brace_width;
    uint32_t brace_code;
    nk_error_t err = peek(parser, &brace_width, &brace_code);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (brace_code == '{') {
      parser->pattern_bytes += brace_width;  // consume `{`
      return lex_char_name_escape(parser, out_token);
    }
  }

  bool is_handled = false;
  nk_error_t err = lex_common_escape(parser, escape_bytes, width, code, out_retry, &is_handled, out_token);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (is_handled) {
    return NK_SUCCESS;
  }

  if (is_ascii_alnum(code)) {
    return lex_unknown_escape(parser, code, out_token);
  }

  out_token->type = TK_CODE;
  out_token->data.code.value = code;
  out_token->data.code.code_bytes = out_token->span_bytes;
  out_token->data.code.code_bytes_end = parser->pattern_bytes;
  return NK_SUCCESS;
}

// Appends `code` to the ASCII word `buf` of `cap` bytes; a code out of ASCII
// or a word too long makes it unknown (`*fits` is false).
static inline void append_ascii_word(char* buf, size_t cap, size_t* len, bool* fits, uint32_t code) {
  if (code >= 0x80 || *len >= cap) {
    *fits = false;
    return;
  }
  buf[(*len)++] = (char)code;
}

static inline bool ascii_word_equals(const char* buf, size_t len, bool fits, const char* word) {
  return fits && len == strlen(word) && memcmp(buf, word, len) == 0;
}

/**
 * Lexes a switch `(*name)` or `(*name=off)`, after `(*` beginning at
 * `switch_begin`. Only `(` followed by `*` is a switch, also under `x`.
 */
static nk_error_t lex_switch(nk_parser_t* parser, const uint8_t* switch_begin, token_t* out_token) {
  char name[32];
  size_t name_len = 0;
  bool name_fits = true;
  char value[8];
  size_t value_len = 0;
  bool value_fits = true;
  bool has_value = false;

  const uint8_t* name_bytes = parser->pattern_bytes;
  const uint8_t* name_bytes_end = NULL;
  const uint8_t* value_bytes = NULL;
  const uint8_t* close_bytes = NULL;

  while (close_bytes == NULL) {
    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      set_error_span_to_current(parser, switch_begin);
      return NK_ERR_INCOMPLETE_SWITCH;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (code == ')') {
      close_bytes = parser->pattern_bytes - width;
    } else if (code == '=' && !has_value) {
      has_value = true;
      name_bytes_end = parser->pattern_bytes - width;
      value_bytes = parser->pattern_bytes;
    } else if (has_value) {
      append_ascii_word(value, sizeof(value), &value_len, &value_fits, code);
    } else {
      append_ascii_word(name, sizeof(name), &name_len, &name_fits, code);
    }
  }
  if (!has_value) {
    name_bytes_end = close_bytes;
  }

  switch_kind_t kind;
  if (ascii_word_equals(name, name_len, name_fits, "class_sets")) {
    kind = SWITCH_CLASS_SETS;
  } else if (ascii_word_equals(name, name_len, name_fits, "unicode_consistent")) {
    kind = SWITCH_UNICODE_CONSISTENT;
  } else if (ascii_word_equals(name, name_len, name_fits, "strict_escapes")) {
    kind = SWITCH_STRICT_ESCAPES;
  } else {
    set_error_span(parser, name_bytes, name_bytes_end);
    return NK_ERR_UNDEFINED_SWITCH;
  }

  if (has_value && !ascii_word_equals(value, value_len, value_fits, "off")) {
    set_error_span(parser, value_bytes, close_bytes);
    return NK_ERR_INVALID_SWITCH_VALUE;
  }

  out_token->type = TK_SWITCH;
  out_token->data.switch_.kind = kind;
  out_token->data.switch_.is_on = !has_value;
  return NK_SUCCESS;
}

static nk_error_t lex_impl(nk_parser_t* parser, token_t* out_token) {
  out_token->span_bytes = parser->pattern_bytes;
  out_token->span_bytes_end = NULL;

  bool has_pending_unicode_escape = false;
  nk_error_t err = lex_pending_unicode_escape_in_brace(parser, out_token, &has_pending_unicode_escape);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (has_pending_unicode_escape) {
    return NK_SUCCESS;
  }

  bool retry = true;

  while (retry) {
    retry = false;
    out_token->span_bytes = parser->pattern_bytes;

    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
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
      case ' ':
      case '\t':
      case '\n':
      case '\r':
      case '\f':
        // These whitespace characters are ignored in extended mode.
        if (parser->is_extended_mode) {
          retry = true;
          continue;
        }
        break;

      case '#':
        // In extended mode, `#` is the start of a comment.
        if (parser->is_extended_mode) {
          while (parser->pattern_bytes < parser->pattern_bytes_end) {
            int8_t width;
            uint32_t code;
            nk_error_t err = consume(parser, &width, &code);
            if (err != NK_SUCCESS) {
              return err;
            }

            if (code == '\n') {
              break;
            }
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
      {
        out_token->type = TK_QUANTIFIER;
        out_token->data.quantifier.min = 0;
        out_token->data.quantifier.has_max = false;
        out_token->data.quantifier.max = 0;
        nk_error_t err = lex_quantifier_type(parser, &out_token->data.quantifier.type, true);
        if (err != NK_SUCCESS) {
          return err;
        }
        return NK_SUCCESS;
      }

      case '+':
      {
        out_token->type = TK_QUANTIFIER;
        out_token->data.quantifier.min = 1;
        out_token->data.quantifier.has_max = false;
        out_token->data.quantifier.max = 0;
        nk_error_t err = lex_quantifier_type(parser, &out_token->data.quantifier.type, true);
        if (err != NK_SUCCESS) {
          return err;
        }
        return NK_SUCCESS;
      }

      case '?':
      {
        out_token->type = TK_QUANTIFIER;
        out_token->data.quantifier.min = 0;
        out_token->data.quantifier.has_max = true;
        out_token->data.quantifier.max = 1;
        nk_error_t err = lex_quantifier_type(parser, &out_token->data.quantifier.type, true);
        if (err != NK_SUCCESS) {
          return err;
        }
        return NK_SUCCESS;
      }

      case '{':
      {
        const uint8_t* pattern_bytes_backup = parser->pattern_bytes;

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
          parser->pattern_bytes = pattern_bytes_backup;
          break;
        }

        err = lex_quantifier_type(parser, &out_token->data.quantifier.type, allows_reluctant);
        if (err != NK_SUCCESS) {
          return err;
        }
        return NK_SUCCESS;
      }

      case '(':
      {
        const uint8_t* group_open_begin = parser->pattern_bytes - width;
        if (parser->pattern_bytes < parser->pattern_bytes_end) {
          int8_t width;
          uint32_t code;
          nk_error_t err = peek(parser, &width, &code);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (code == '*') {
            parser->pattern_bytes += width;  // consume `*`
            return lex_switch(parser, group_open_begin, out_token);
          }

          if (code == '?') {
            const uint8_t* group_specifier_begin = group_open_begin;
            parser->pattern_bytes += width;  // consume `?`

            if (parser->pattern_bytes >= parser->pattern_bytes_end) {
              set_error_span_to_current(parser, group_specifier_begin);
              return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
            }

            err = peek(parser, &width, &code);
            if (err != NK_SUCCESS) {
              return err;
            }

            switch (code) {
              case '#':
              {
                // A comment group: `(?#...)`. A backslash escapes the next
                // character, so `(?#a\)b)` is one comment.
                parser->pattern_bytes += width;
                bool is_closed = false;
                while (parser->pattern_bytes < parser->pattern_bytes_end) {
                  int8_t width;
                  uint32_t code;
                  nk_error_t err = consume(parser, &width, &code);
                  if (err != NK_SUCCESS) {
                    return err;
                  }

                  if (code == '\\') {
                    if (parser->pattern_bytes < parser->pattern_bytes_end) {
                      err = consume(parser, &width, &code);
                      if (err != NK_SUCCESS) {
                        return err;
                      }
                    }
                    continue;
                  }

                  if (code == ')') {
                    is_closed = true;
                    break;
                  }
                }
                if (!is_closed) {
                  set_error_span_to_current(parser, out_token->span_bytes);
                  return NK_ERR_UNTERMINATED_GROUP;
                }
                retry = true;
                continue;
              }

              case '=':
                parser->pattern_bytes += width;
                out_token->type = TK_LOOKAROUND_OPEN;
                out_token->data.assertion.type = NK_ASSERTION_TYPE_POSITIVE_LOOKAHEAD;
                return NK_SUCCESS;
              case '!':
                parser->pattern_bytes += width;
                out_token->type = TK_LOOKAROUND_OPEN;
                out_token->data.assertion.type = NK_ASSERTION_TYPE_NEGATIVE_LOOKAHEAD;
                return NK_SUCCESS;
              case '>':
                parser->pattern_bytes += width;
                out_token->type = TK_ATOMIC_OPEN;
                return NK_SUCCESS;
              case '~':
                parser->pattern_bytes += width;
                out_token->type = TK_ABSENCE_OPEN;
                return NK_SUCCESS;

              case '<':
              {
                parser->pattern_bytes += width;
                if (parser->pattern_bytes >= parser->pattern_bytes_end) {
                  set_error_span_to_current(parser, group_specifier_begin);
                  return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                }

                int8_t lookbehind_width;
                uint32_t lookbehind_code;
                nk_error_t err = peek(parser, &lookbehind_width, &lookbehind_code);
                if (err != NK_SUCCESS) {
                  if (err == NK_ERR_INCOMPLETE_GROUP_SPECIFIER) {
                    set_error_span_to_current(parser, group_specifier_begin);
                  }
                  return err;
                }

                if (lookbehind_code == '=') {
                  parser->pattern_bytes += lookbehind_width;
                  out_token->type = TK_LOOKAROUND_OPEN;
                  out_token->data.assertion.type = NK_ASSERTION_TYPE_POSITIVE_LOOKBEHIND;
                  return NK_SUCCESS;
                } else if (lookbehind_code == '!') {
                  parser->pattern_bytes += lookbehind_width;
                  out_token->type = TK_LOOKAROUND_OPEN;
                  out_token->data.assertion.type = NK_ASSERTION_TYPE_NEGATIVE_LOOKBEHIND;
                  return NK_SUCCESS;
                }

                parser->pattern_bytes -= width;  // put back `<`
                NARAKU_FALLTHROUGH;
              }

              case '\'':
              {
                parser->pattern_bytes += width;  // consume `'` or `<`
                const uint8_t* group_name_begin = parser->pattern_bytes;

                uint32_t name_terminator = code == '\'' ? '\'' : '>';
                uint32_t capture_num;
                bool has_name;
                nk_pbuf_t name_buf;
                nk_error_t err = lex_capture_num_or_name(
                  parser,
                  name_terminator,
                  NULL,
                  &capture_num,
                  &has_name,
                  &name_buf,
                  NK_ERR_INCOMPLETE_GROUP_SPECIFIER
                );
                if (err != NK_SUCCESS) {
                  return err;
                }

                if (!has_name) {
                  set_error_span_to_current(parser, group_name_begin);
                  return NK_ERR_INVALID_GROUP_NAME;
                }

                err = peek(parser, &width, &code);
                if (err != NK_SUCCESS) {
                  return err;
                }

                if (code != name_terminator) {
                  set_error_span_to_current(parser, group_specifier_begin);
                  return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                }
                parser->pattern_bytes += width;  // consume `'` or `>`

                out_token->type = TK_NAMED_GROUP_OPEN;
                out_token->data.named_group.name_buf = name_buf;

                return NK_SUCCESS;
              }

              case '(':
              {
                parser->pattern_bytes += width;  // consume `(`

                if (parser->pattern_bytes >= parser->pattern_bytes_end) {
                  set_error_span_to_current(parser, group_specifier_begin);
                  return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                }

                int8_t width;
                uint32_t code;
                nk_error_t err = peek(parser, &width, &code);
                if (err != NK_SUCCESS) {
                  return err;
                }

                const uint8_t* name_bytes_for_error_report = parser->pattern_bytes;
                const uint8_t* name_bytes_end_for_error_report = parser->pattern_bytes;

                uint32_t capture_num;
                bool has_name;
                nk_pbuf_t name_buf;
                bool has_depth;
                int32_t depth;

                if (is_decimal_digit(code) || code == '-' || code == '+') {
                  nk_error_t err = lex_capture_num_or_name_with_depth(
                    parser,
                    ')',
                    &capture_num,
                    &has_name,
                    &name_buf,
                    &has_depth,
                    &depth,
                    NK_ERR_INCOMPLETE_GROUP_SPECIFIER
                  );
                  if (err != NK_SUCCESS) {
                    if (err == NK_ERR_INCOMPLETE_GROUP_SPECIFIER) {
                      set_error_span_to_current(parser, group_specifier_begin);
                    }
                    return err;
                  }
                  name_bytes_end_for_error_report = parser->pattern_bytes;
                } else if (code == '\'' || code == '<') {
                  parser->pattern_bytes += width;  // consume `'` or `<`
                  name_bytes_for_error_report = parser->pattern_bytes;

                  uint32_t name_terminator = code == '\'' ? '\'' : '>';
                  nk_error_t err = lex_capture_num_or_name_with_depth(
                    parser,
                    name_terminator,
                    &capture_num,
                    &has_name,
                    &name_buf,
                    &has_depth,
                    &depth,
                    NK_ERR_INCOMPLETE_GROUP_SPECIFIER
                  );
                  if (err != NK_SUCCESS) {
                    if (err == NK_ERR_INCOMPLETE_GROUP_SPECIFIER) {
                      set_error_span_to_current(parser, group_specifier_begin);
                    }
                    return err;
                  }

                  if (parser->pattern_bytes >= parser->pattern_bytes_end) {
                    set_error_span_to_current(parser, group_specifier_begin);
                    return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                  }
                  name_bytes_end_for_error_report = parser->pattern_bytes;

                  err = peek(parser, &width, &code);
                  if (err != NK_SUCCESS) {
                    return err;
                  }

                  if (code != name_terminator) {
                    set_error_span_to_current(parser, group_specifier_begin);
                    return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                  }

                  parser->pattern_bytes += width;  // consume `'` or `>`
                } else {
                  set_error_span_to_current(parser, group_specifier_begin);
                  return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                }

                if (!has_name && capture_num == 0) {
                  parser->error_bytes = name_bytes_for_error_report;
                  parser->error_bytes_end = name_bytes_end_for_error_report;
                  return NK_ERR_INVALID_CONDITIONAL_CAPTURE_NUMBER;
                }

                if (has_name && name_buf.bytes >= name_buf.bytes_end) {
                  parser->error_bytes = name_bytes_for_error_report;
                  parser->error_bytes_end = name_bytes_end_for_error_report;
                  return NK_ERR_EMPTY_GROUP_NAME;
                }

                if (parser->pattern_bytes >= parser->pattern_bytes_end) {
                  set_error_span_to_current(parser, group_specifier_begin);
                  return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                }

                err = peek(parser, &width, &code);
                if (err != NK_SUCCESS) {
                  return err;
                }

                if (code != ')') {
                  set_error_span_to_current(parser, group_specifier_begin);
                  return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
                }
                parser->pattern_bytes += width;  // consume `)`

                out_token->type = TK_CONDITIONAL_OPEN;
                if (has_name) {
                  out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_NAME;
                  out_token->data.back_ref.name_buf = name_buf;
                  out_token->data.back_ref.capture_num = 0;
                } else {
                  out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_CAPTURE_NUM;
                  out_token->data.back_ref.capture_num = capture_num;
                }
                out_token->data.back_ref.has_depth = has_depth;
                out_token->data.back_ref.depth = has_depth ? depth : 0;

                return NK_SUCCESS;
              }

              case 'i':
              case 'm':
              case 'x':
              case 'd':
              case 'a':
              case 'u':
              case 'S':
              case 'F':
              case 'A':
              case 'T':
              case 'L':
              case 'D':
              case '-':
              case ':':
              {
                out_token->data.option.is_extended_mode = parser->is_extended_mode;
                out_token->data.option.is_ignore_case = parser->is_ignore_case;
                out_token->data.option.dot_allows_newline = parser->dot_allows_newline;
                out_token->data.option.char_type_is_ascii_only = parser->char_type_is_ascii_only;
                out_token->data.option.posix_char_class_is_ascii_only = parser->posix_char_class_is_ascii_only;
                out_token->data.option.fold_flags = parser->fold_flags;

                bool is_positive = true;

                while (parser->pattern_bytes < parser->pattern_bytes_end) {
                  int8_t width;
                  uint32_t code;
                  nk_error_t err = peek(parser, &width, &code);
                  if (err != NK_SUCCESS) {
                    return err;
                  }

                  switch (code) {
                    case 'i':
                      parser->pattern_bytes += width;
                      out_token->data.option.is_ignore_case = is_positive;
                      break;
                    case 'm':
                      parser->pattern_bytes += width;
                      out_token->data.option.dot_allows_newline = is_positive;
                      break;
                    case 'x':
                      parser->pattern_bytes += width;
                      out_token->data.option.is_extended_mode = is_positive;
                      break;
                    case 'd':
                      if (!is_positive) {
                        set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                        return NK_ERR_NON_BOOLEAN_GROUP_OPTION;
                      }
                      parser->pattern_bytes += width;
                      out_token->data.option.char_type_is_ascii_only = true;
                      out_token->data.option.posix_char_class_is_ascii_only = false;
                      break;
                    case 'a':
                      if (!is_positive) {
                        set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                        return NK_ERR_NON_BOOLEAN_GROUP_OPTION;
                      }
                      parser->pattern_bytes += width;
                      out_token->data.option.char_type_is_ascii_only = true;
                      out_token->data.option.posix_char_class_is_ascii_only = true;
                      break;
                    case 'u':
                      if (!is_positive) {
                        set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                        return NK_ERR_NON_BOOLEAN_GROUP_OPTION;
                      }
                      parser->pattern_bytes += width;
                      out_token->data.option.char_type_is_ascii_only = false;
                      out_token->data.option.posix_char_class_is_ascii_only = false;
                      break;
                    case 'S':
                      if (!is_positive) {
                        set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                        return NK_ERR_NON_BOOLEAN_GROUP_OPTION;
                      }
                      parser->pattern_bytes += width;
                      out_token->data.option.fold_flags &= (nk_fold_flag_t)~NK_FOLD_FULL;
                      break;
                    case 'F':
                      if (!is_positive) {
                        set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                        return NK_ERR_NON_BOOLEAN_GROUP_OPTION;
                      }
                      parser->pattern_bytes += width;
                      out_token->data.option.fold_flags |= NK_FOLD_FULL;
                      break;
                    case 'A':
                    case 'T':
                    case 'L':
                    case 'D':
                      // The tailoring of the case folding is one value, as the
                      // character types `d`, `a` and `u`:
                      // the last one wins, an inner group replaces the outer one,
                      // and it cannot be negated. `D` is no tailoring.
                      if (!is_positive) {
                        set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                        return NK_ERR_NON_BOOLEAN_GROUP_OPTION;
                      }
                      parser->pattern_bytes += width;
                      out_token->data.option.fold_flags = with_fold_tailoring(
                        out_token->data.option.fold_flags,
                        code == 'A'   ? NK_FOLD_ASCII_ONLY
                        : code == 'T' ? NK_FOLD_TURKISH_AZERI
                        : code == 'L' ? NK_FOLD_LITHUANIAN
                                      : NK_FOLD_DEFAULT
                      );
                      break;
                    case '-':
                      if (!is_positive) {
                        report_warning(
                          parser,
                          NK_WARN_REDUNDANT_GROUP_OPTION_MINUS,
                          parser->pattern_bytes,
                          parser->pattern_bytes + width
                        );
                        parser->pattern_bytes += width;
                        break;
                      }
                      parser->pattern_bytes += width;
                      is_positive = false;
                      break;
                    case ':':
                      parser->pattern_bytes += width;
                      out_token->type = TK_OPTION_GROUP_OPEN;
                      return NK_SUCCESS;
                    case ')':
                      parser->pattern_bytes += width;
                      out_token->type = TK_OPTION;
                      return NK_SUCCESS;
                    default:
                      set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                      return NK_ERR_UNDEFINED_GROUP_OPTION;
                  }
                }

                set_error_span_to_current(parser, group_specifier_begin);
                return NK_ERR_INCOMPLETE_GROUP_SPECIFIER;
              }

              default:
                set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes + width);
                return NK_ERR_UNDEFINED_GROUP_OPTION;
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
        const uint8_t* escape_bytes = parser->pattern_bytes - width;
        if (parser->pattern_bytes >= parser->pattern_bytes_end) {
          return NK_ERR_INCOMPLETE_ESCAPE;
        }

        nk_error_t err = consume(parser, &width, &code);
        if (err != NK_SUCCESS) {
          return err;
        }

        switch (code) {
          // Grahpeme cluster/keep operator/newline:
          case 'X':
            out_token->type = TK_GRAPHEME_CLUSTER;
            return NK_SUCCESS;
          case 'K':
            out_token->type = TK_KEEP;
            return NK_SUCCESS;
          case 'R':
            out_token->type = TK_NEWLINE;
            return NK_SUCCESS;

          // Assertions:
          case 'b':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_WORD_BOUNDARY;
            return NK_SUCCESS;
          case 'B':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_NON_WORD_BOUNDARY;
            return NK_SUCCESS;
          case 'y':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_GRAPHEME_BOUNDARY;
            return NK_SUCCESS;
          case 'Y':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY;
            return NK_SUCCESS;
          case 'A':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_BEGIN_OF_STRING;
            return NK_SUCCESS;
          case 'z':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_END_OF_STRING_STRICT;
            return NK_SUCCESS;
          case 'Z':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_END_OF_STRING_LOOSE;
            return NK_SUCCESS;
          case 'G':
            out_token->type = TK_ASSERTION;
            out_token->data.assertion.type = NK_ASSERTION_TYPE_BEGIN_OF_MATCHING;
            return NK_SUCCESS;

          // Named back-reference (`\k<name>`, `\k'name'`):
          case 'k':
          {
            const uint8_t* back_ref_begin = out_token->span_bytes;
            if (parser->pattern_bytes >= parser->pattern_bytes_end) {
              return lex_unknown_escape(parser, 'k', out_token);
            }

            int8_t next_width;
            uint32_t next_code;
            nk_error_t err = peek(parser, &next_width, &next_code);
            if (err != NK_SUCCESS) {
              return err;
            }

            if (next_code != '<' && next_code != '\'') {
              return lex_unknown_escape(parser, 'k', out_token);
            }

            parser->pattern_bytes += next_width;  // consume `<` or `'`
            const uint8_t* name_bytes_for_error_report = parser->pattern_bytes;

            uint32_t name_terminator = next_code == '\'' ? '\'' : '>';
            bool has_name = true;
            nk_pbuf_t name_buf;
            uint32_t capture_num;
            bool has_depth;
            int32_t depth;
            err = lex_capture_num_or_name_with_depth(
              parser,
              name_terminator,
              &capture_num,
              &has_name,
              &name_buf,
              &has_depth,
              &depth,
              NK_ERR_INCOMPLETE_BACK_REF
            );
            if (err != NK_SUCCESS) {
              if (err == NK_ERR_INCOMPLETE_BACK_REF) {
                set_error_span_to_current(parser, back_ref_begin);
              }
              return err;
            }

            if (parser->pattern_bytes >= parser->pattern_bytes_end) {
              set_error_span_to_current(parser, back_ref_begin);
              return NK_ERR_INCOMPLETE_BACK_REF;
            }

            if (has_name && name_buf.bytes >= name_buf.bytes_end) {
              parser->error_bytes = name_bytes_for_error_report;
              parser->error_bytes_end = parser->pattern_bytes;
              return NK_ERR_EMPTY_GROUP_NAME;
            }

            if (!has_name && capture_num == 0) {
              parser->error_bytes = name_bytes_for_error_report;
              parser->error_bytes_end = parser->pattern_bytes;
              return NK_ERR_INVALID_BACK_REF;
            }

            err = consume(parser, &next_width, &next_code);
            if (err != NK_SUCCESS) {
              return err;
            }

            if (next_code != name_terminator) {
              set_error_span_to_current(parser, back_ref_begin);
              return NK_ERR_INCOMPLETE_BACK_REF;
            }

            out_token->type = TK_BACK_REF;
            if (has_name) {
              out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_NAME;
              out_token->data.back_ref.name_buf = name_buf;
              out_token->data.back_ref.capture_num = 0;
            } else {
              out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_CAPTURE_NUM;
              out_token->data.back_ref.capture_num = capture_num;
            }
            out_token->data.back_ref.has_depth = has_depth;
            out_token->data.back_ref.depth = has_depth ? depth : 0;

            return NK_SUCCESS;
          }

          // Sub-expression call (`\g<name>` or `\g'name'`):
          case 'g':
          {
            const uint8_t* subexp_call_begin = out_token->span_bytes;
            if (parser->pattern_bytes >= parser->pattern_bytes_end) {
              return lex_unknown_escape(parser, 'g', out_token);
            }

            int8_t next_width;
            uint32_t next_code;
            nk_error_t err = peek(parser, &next_width, &next_code);
            if (err != NK_SUCCESS) {
              return err;
            }

            if (next_code != '<' && next_code != '\'') {
              return lex_unknown_escape(parser, 'g', out_token);
            }

            parser->pattern_bytes += next_width;  // consume `<` or `'`
            const uint8_t* name_bytes_for_error_report = parser->pattern_bytes;

            uint32_t name_terminator = next_code == '\'' ? '\'' : '>';
            uint32_t capture_num;
            bool has_name;
            nk_pbuf_t name_buf;
            err = lex_capture_num_or_name(
              parser,
              name_terminator,
              NULL,
              &capture_num,
              &has_name,
              &name_buf,
              NK_ERR_INCOMPLETE_SUBEXP_CALL
            );
            if (err != NK_SUCCESS) {
              if (err == NK_ERR_INCOMPLETE_SUBEXP_CALL) {
                set_error_span_to_current(parser, subexp_call_begin);
              }
              return err;
            }

            if (parser->pattern_bytes >= parser->pattern_bytes_end) {
              set_error_span_to_current(parser, subexp_call_begin);
              return NK_ERR_INCOMPLETE_SUBEXP_CALL;
            }

            if (has_name && name_buf.bytes >= name_buf.bytes_end) {
              parser->error_bytes = name_bytes_for_error_report;
              parser->error_bytes_end = parser->pattern_bytes;
              return NK_ERR_EMPTY_GROUP_NAME;
            }

            err = consume(parser, &next_width, &next_code);
            if (err != NK_SUCCESS) {
              return err;
            }

            if (next_code != name_terminator) {
              set_error_span_to_current(parser, subexp_call_begin);
              return NK_ERR_INCOMPLETE_SUBEXP_CALL;
            }

            out_token->type = TK_CALL;
            if (has_name) {
              out_token->data.call.target_kind = NK_CALL_TARGET_KIND_NAME;
              out_token->data.call.capture_num = 0;
              out_token->data.call.name_buf = name_buf;
            } else if (capture_num == 0) {
              out_token->data.call.target_kind = NK_CALL_TARGET_KIND_ROOT;
              out_token->data.call.capture_num = 0;
            } else {
              out_token->data.call.target_kind = NK_CALL_TARGET_KIND_CAPTURE_NUM;
              out_token->data.call.capture_num = capture_num;
            }

            return NK_SUCCESS;
          }

          // Back reference (e.g., `\1`, `\2`, ..., `\9`) or octal escape:
          case '1':
          case '2':
          case '3':
          case '4':
          case '5':
          case '6':
          case '7':
          case '8':
          case '9':
          {
            const uint8_t* pattern_bytes_backup = parser->pattern_bytes;
            parser->pattern_bytes -= width;  // put back the digit for lexing the back-reference number

            uint32_t num;
            nk_error_t err =
              lex_decimal_number(parser, &num, parser->limits.bare_back_ref_max_num, NK_ERR_INTERNAL_ERROR);
            if (err != NK_SUCCESS && err != NK_ERR_INTERNAL_ERROR) {
              return err;
            }

            if (err == NK_SUCCESS && (num <= 9 || num <= parser->num_capture_groups)) {
              out_token->type = TK_BACK_REF;
              out_token->data.back_ref.target_kind = NK_REF_TARGET_KIND_CAPTURE_NUM;
              out_token->data.back_ref.capture_num = num;
              out_token->data.back_ref.has_depth = false;
              out_token->data.back_ref.depth = 0;
              return NK_SUCCESS;
            }

            parser->pattern_bytes = pattern_bytes_backup;
            NARAKU_FALLTHROUGH;
          }

          // Other case: treat the escaped character as a code itself.
          default:
            err = lex_escaped_token_common(parser, escape_bytes, width, code, &retry, out_token);
            if (err != NK_SUCCESS) {
              return err;
            }
            if (retry) {
              continue;
            }
            return NK_SUCCESS;
        }
      }
    }

    if (code == ']') {
      report_warning(
        parser,
        NK_WARN_LITERAL_RIGHT_BRACKET_OUTSIDE_CHAR_CLASS,
        out_token->span_bytes,
        parser->pattern_bytes
      );
    }

    out_token->type = TK_LITERAL;
    out_token->data.literal.bytes = parser->pattern_bytes - width;
    out_token->data.literal.bytes_end = parser->pattern_bytes;

    return NK_SUCCESS;
  }

  return NK_ERR_PARSER_BUG;  // unreachable
}

static inline nk_error_t lex(nk_parser_t* parser, token_t* out_token) {
  nk_error_t err = lex_impl(parser, out_token);
  if (err != NK_SUCCESS) {
    // If an error location is not set yet, we set it to the current position for better error
    // reporting.
    if (parser->error_bytes == NULL) {
      parser->error_bytes = parser->pattern_bytes;
      parser->error_bytes_end = parser->pattern_bytes;
    }

    return err;
  }

  out_token->span_bytes_end = parser->pattern_bytes;
  return NK_SUCCESS;
}

/**
 * Finds the end of a collating element `[.x.]` or an equivalence class
 * `[=x=]` beginning at the current position (just after `[`), where
 * `delimiter` (`.` or `=`, `delimiter_width` bytes) is the next character.
 * Returns the end of the closing `]`, or `NULL` if `delimiter` and `]` do not
 * appear before another `[` or `]`. Nothing is consumed.
 */
static const uint8_t* find_posix_bracket_end(nk_parser_t* parser, int8_t delimiter_width, uint32_t delimiter) {
  const uint8_t* bytes = parser->pattern_bytes + delimiter_width;
  bool follows_delimiter = false;

  while (bytes < parser->pattern_bytes_end) {
    nk_char_t r = nk_scheme_next(parser->enc->scheme, bytes, (size_t)(parser->pattern_bytes_end - bytes));
    if (r.status != NK_CHAR_VALID) {
      return NULL;
    }

    if (r.code == ']') {
      return follows_delimiter ? bytes + r.len : NULL;
    }
    if (r.code == '[') {
      return NULL;
    }

    follows_delimiter = r.code == delimiter;
    bytes += r.len;

    if (r.code == '\\' && bytes < parser->pattern_bytes_end) {
      nk_char_t next = nk_scheme_next(parser->enc->scheme, bytes, (size_t)(parser->pattern_bytes_end - bytes));
      if (next.status != NK_CHAR_VALID) {
        return NULL;
      }
      bytes += next.len;
    }
  }

  return NULL;
}

static nk_error_t lex_posix_char_class_name(
  nk_parser_t* parser,
  bool* out_is_closed,
  nk_pbuf_t* out_name_buf,
  const uint8_t** out_name_bytes_end_for_error_report
) {
  *out_is_closed = false;
  out_name_buf->type = NK_PBUF_VIEW;
  out_name_buf->bytes = out_name_buf->bytes_end = parser->pattern_bytes;

  while (parser->pattern_bytes < parser->pattern_bytes_end) {
    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (code == '[' || code == ']') {
      return NK_SUCCESS;  // unclosed
    }

    if (code == ':') {
      if (parser->pattern_bytes >= parser->pattern_bytes_end) {
        return NK_SUCCESS;  // unclosed
      }

      int8_t bracket_width;
      uint32_t bracket_code;
      err = peek(parser, &bracket_width, &bracket_code);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (bracket_code == ']') {
        *out_name_bytes_end_for_error_report = parser->pattern_bytes - width;  // exclude `:`
        parser->pattern_bytes += bracket_width;                                // consume `]`
        *out_is_closed = true;
        return NK_SUCCESS;
      }
    }

    if (code == '\\') {
      const uint8_t* escape_bytes = parser->pattern_bytes - width;
      if (parser->pattern_bytes >= parser->pattern_bytes_end) {
        return NK_ERR_INCOMPLETE_ESCAPE;
      }

      int8_t width;
      uint32_t code;
      nk_error_t err = peek(parser, &width, &code);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (code == 'u') {
        parser->pattern_bytes += width;  // consume `u`

        uint32_t code;
        bool u_is_unclosed_brace;
        const uint8_t* code_bytes;
        const uint8_t* code_bytes_end;
        nk_error_t err =
          lex_unicode_escape(parser, escape_bytes, &code, &u_is_unclosed_brace, &code_bytes, &code_bytes_end);
        if (err != NK_SUCCESS) {
          return err;
        }

        while (true) {
          nk_error_t err = ink_pbuf_append_code(&parser->arena, out_name_buf, parser->enc, code);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (!u_is_unclosed_brace) {
            break;
          }

          const uint8_t* code_bytes;
          const uint8_t* code_bytes_end;
          err = lex_unicode_escape_in_brace(parser, &code, &u_is_unclosed_brace, &code_bytes, &code_bytes_end);
          if (err != NK_SUCCESS) {
            return err;
          }
        }

        continue;
      }

      err = lex_escape_bytes(parser, escape_bytes, &code);
      if (err != NK_SUCCESS) {
        return err;
      }

      err = ink_pbuf_append_code(&parser->arena, out_name_buf, parser->enc, code);
      if (err != NK_SUCCESS) {
        return err;
      }

      continue;
    }

    nk_pbuf_t literal_pbuf = {
      .type = NK_PBUF_VIEW,
      .bytes = parser->pattern_bytes - width,
      .bytes_end = parser->pattern_bytes
    };
    err = ink_pbuf_append(&parser->arena, out_name_buf, &literal_pbuf);
    if (err != NK_SUCCESS) {
      return err;
    }
  }

  return NK_SUCCESS;  // unclosed
}

typedef struct poxis_char_class_entry {
  const uint8_t* name;
  nk_posix_char_class_t char_class;
} posix_char_class_entry_t;

static const posix_char_class_entry_t posix_char_class_entries[] = {
  {(const uint8_t*)"alnum", NK_POSIX_CHAR_CLASS_ALNUM},
  {(const uint8_t*)"alpha", NK_POSIX_CHAR_CLASS_ALPHA},
  {(const uint8_t*)"blank", NK_POSIX_CHAR_CLASS_BLANK},
  {(const uint8_t*)"cntrl", NK_POSIX_CHAR_CLASS_CNTRL},
  {(const uint8_t*)"digit", NK_POSIX_CHAR_CLASS_DIGIT},
  {(const uint8_t*)"graph", NK_POSIX_CHAR_CLASS_GRAPH},
  {(const uint8_t*)"lower", NK_POSIX_CHAR_CLASS_LOWER},
  {(const uint8_t*)"print", NK_POSIX_CHAR_CLASS_PRINT},
  {(const uint8_t*)"punct", NK_POSIX_CHAR_CLASS_PUNCT},
  {(const uint8_t*)"space", NK_POSIX_CHAR_CLASS_SPACE},
  {(const uint8_t*)"upper", NK_POSIX_CHAR_CLASS_UPPER},
  {(const uint8_t*)"xdigit", NK_POSIX_CHAR_CLASS_XDIGIT},
};

static nk_error_t name_to_posix_char_class(
  const nk_encoding_t* enc,
  const uint8_t* name_bytes,
  const uint8_t* name_bytes_end,
  nk_posix_char_class_t* out_char_class
) {
  if (name_bytes >= name_bytes_end) {
    return NK_ERR_EMPTY_POSIX_CHAR_CLASS_NAME;
  }

  for (size_t i = 0; i < sizeof(posix_char_class_entries) / sizeof(posix_char_class_entry_t); i++) {
    const posix_char_class_entry_t* entry = &posix_char_class_entries[i];
    const uint8_t* entry_name_bytes = entry->name;
    const uint8_t* name_bytes_for_check = name_bytes;
    while (*entry_name_bytes != '\0' && name_bytes_for_check < name_bytes_end) {
      nk_char_t r = nk_scheme_next(enc->scheme, name_bytes_for_check, (size_t)(name_bytes_end - name_bytes_for_check));
      if (r.status == NK_CHAR_INCOMPLETE) {
        return NK_ERR_INCOMPLETE_BYTE_SEQUENCE;
      }
      if (r.status == NK_CHAR_INVALID) {
        return NK_ERR_INVALID_BYTE_SEQUENCE_IN_PATTERN;
      }

      if (r.code != *entry_name_bytes) {
        break;
      }

      entry_name_bytes++;
      name_bytes_for_check += r.len;
    }

    if (*entry_name_bytes == '\0' && name_bytes_for_check == name_bytes_end) {
      *out_char_class = entry->char_class;
      return NK_SUCCESS;
    }
  }

  return NK_ERR_INVALID_POSIX_CHAR_CLASS_NAME;
}

// Whether the next two characters are both `c` (e.g., `&&`). Nothing is
// consumed.
static nk_error_t peek_doubled(nk_parser_t* parser, uint32_t c, bool* out_is_doubled) {
  *out_is_doubled = false;
  const uint8_t* pattern_bytes_backup = parser->pattern_bytes;
  for (int i = 0; i < 2; i++) {
    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
      parser->pattern_bytes = pattern_bytes_backup;
      return NK_SUCCESS;
    }
    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS || code != c) {
      parser->pattern_bytes = pattern_bytes_backup;
      return err;
    }
  }
  parser->pattern_bytes = pattern_bytes_backup;
  *out_is_doubled = true;
  return NK_SUCCESS;
}

// Whether an operator of character classes follows: `&&`, and under
// `(*class_sets)` `--` and `~~`. Nothing is consumed.
static nk_error_t peek_char_class_operator(nk_parser_t* parser, bool* out_is_operator) {
  nk_error_t err = peek_doubled(parser, '&', out_is_operator);
  if (err != NK_SUCCESS || *out_is_operator || !parser->class_sets) {
    return err;
  }
  err = peek_doubled(parser, '-', out_is_operator);
  if (err != NK_SUCCESS || *out_is_operator) {
    return err;
  }
  return peek_doubled(parser, '~', out_is_operator);
}

typedef enum lex_cc_state {
  CC_STATE_BEGIN,
  CC_STATE_BEGIN_AFTER_NEGATION,
  CC_STATE_WAIT_RANGE_BEGIN,
  CC_STATE_HAS_RANGE_BEGIN,
  CC_STATE_WAIT_RANGE_END,
} lex_cc_state_t;

static nk_error_t lex_in_char_class_impl(nk_parser_t* parser, token_t* out_token, lex_cc_state_t state) {
  out_token->span_bytes = parser->pattern_bytes;
  out_token->span_bytes_end = NULL;

  bool has_pending_unicode_escape = false;
  nk_error_t err = lex_pending_unicode_escape_in_brace(parser, out_token, &has_pending_unicode_escape);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (has_pending_unicode_escape) {
    return NK_SUCCESS;
  }

  bool retry = true;

  while (retry) {
    retry = false;
    out_token->span_bytes = parser->pattern_bytes;

    if (parser->pattern_bytes >= parser->pattern_bytes_end) {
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
      case '^':
        if (state == CC_STATE_BEGIN) {
          out_token->type = TK_CHAR_CLASS_NEGATION;
          return NK_SUCCESS;
        }
        break;
      case '-':
      {
        if (parser->class_sets && parser->pattern_bytes < parser->pattern_bytes_end) {
          int8_t next_width;
          uint32_t next_code;
          nk_error_t err = peek(parser, &next_width, &next_code);
          if (err != NK_SUCCESS) {
            return err;
          }
          if (next_code == '-') {
            parser->pattern_bytes += next_width;  // consume `-`
            out_token->type = TK_CHAR_CLASS_DIFFERENCE;
            return NK_SUCCESS;
          }
        }

        bool is_range_hyphen = state == CC_STATE_HAS_RANGE_BEGIN;
        bool is_first = state == CC_STATE_BEGIN || state == CC_STATE_BEGIN_AFTER_NEGATION;
        bool is_last = false;

        if (parser->pattern_bytes >= parser->pattern_bytes_end) {
          is_range_hyphen = false;
          is_last = true;
        }

        int8_t next_width;
        uint32_t next_code;
        if (parser->pattern_bytes < parser->pattern_bytes_end) {
          nk_error_t err = peek(parser, &next_width, &next_code);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (next_code == ']') {
            // `-]` is not a range hyphen
            is_range_hyphen = false;
            is_last = true;
          }
          // `-&&` (and `-~~` under `(*class_sets)`) is not a range hyphen.
          bool is_before_operator;
          err = peek_char_class_operator(parser, &is_before_operator);
          if (err != NK_SUCCESS) {
            return err;
          }
          if (is_before_operator) {
            is_range_hyphen = false;
          }
        }

        if (is_range_hyphen) {
          out_token->type = TK_CHAR_CLASS_RANGE_HYPHEN;
          return NK_SUCCESS;
        }

        if (!is_first && !is_last) {
          report_warning(parser, NK_WARN_LITERAL_HYPHEN_IN_CHAR_CLASS, out_token->span_bytes, parser->pattern_bytes);
        }

        out_token->type = TK_CHAR_CLASS_LITERAL_HYPHEN;
        out_token->data.literal_hyphen.is_first = is_first;
        out_token->data.literal_hyphen.is_last = is_last;

        return NK_SUCCESS;
      }
      case '&':
      {
        if (parser->pattern_bytes >= parser->pattern_bytes_end) {
          break;
        }

        int8_t next_width;
        uint32_t next_code;
        nk_error_t err = peek(parser, &next_width, &next_code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (next_code == '&') {
          parser->pattern_bytes += next_width;  // consume `&`
          out_token->type = TK_CHAR_CLASS_INTERSECTION;
          return NK_SUCCESS;
        }
        break;
      }
      case '~':
      {
        if (!parser->class_sets || parser->pattern_bytes >= parser->pattern_bytes_end) {
          break;
        }

        int8_t next_width;
        uint32_t next_code;
        nk_error_t err = peek(parser, &next_width, &next_code);
        if (err != NK_SUCCESS) {
          return err;
        }

        if (next_code == '~') {
          parser->pattern_bytes += next_width;  // consume `~`
          out_token->type = TK_CHAR_CLASS_SYMMETRIC_DIFFERENCE;
          return NK_SUCCESS;
        }
        break;
      }
      case '[':
      {
        if (parser->pattern_bytes >= parser->pattern_bytes_end) {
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
          const uint8_t* pattern_bytes_backup = parser->pattern_bytes;
          parser->pattern_bytes += colon_width;  // consume `:`

          const uint8_t* name_bytes_for_error_report = parser->pattern_bytes;

          bool is_positive = true;
          if (parser->pattern_bytes < parser->pattern_bytes_end) {
            int8_t negate_width;
            uint32_t negate_code;
            nk_error_t err = peek(parser, &negate_width, &negate_code);
            if (err != NK_SUCCESS) {
              return err;
            }

            if (negate_code == '^') {
              parser->pattern_bytes += negate_width;  // consume `^`
              name_bytes_for_error_report = parser->pattern_bytes;
              is_positive = false;
            }
          }

          bool is_closed = false;
          nk_pbuf_t name_buf;
          const uint8_t* name_bytes_end_for_error_report;
          nk_error_t err = lex_posix_char_class_name(parser, &is_closed, &name_buf, &name_bytes_end_for_error_report);
          if (err != NK_SUCCESS) {
            return err;
          }

          if (is_closed) {
            nk_posix_char_class_t char_class;
            nk_error_t err = name_to_posix_char_class(parser->enc, name_buf.bytes, name_buf.bytes_end, &char_class);
            if (err != NK_SUCCESS) {
              parser->error_bytes = name_bytes_for_error_report;
              parser->error_bytes_end = name_bytes_end_for_error_report;
              return err;
            }

            out_token->type = TK_POSIX_CHAR_CLASS;
            out_token->data.posix_char_class.is_positive = is_positive;
            out_token->data.posix_char_class.char_class = char_class;
            return NK_SUCCESS;
          }

          parser->pattern_bytes = pattern_bytes_backup;
        }

        if (colon_code == '.' || colon_code == '=') {
          const uint8_t* bracket_end = find_posix_bracket_end(parser, colon_width, colon_code);
          if (bracket_end != NULL) {
            set_error_span(parser, out_token->span_bytes, bracket_end);
            return NK_ERR_UNSUPPORTED_POSIX_BRACKET;
          }
        }

        // Onigmo treats `[` as a literal if a pattern contains `:]` after `[:`
        // and the distance is 21 or more characters. This rule seems strange
        // and unreasonable. Furthermore, a pattern such as `"[" + "[:" * N + "x" * 21 + "]"`
        // needs O(N^2) parsing time, so Naraku abandon this rule.

        out_token->type = TK_CHAR_CLASS_OPEN;
        return NK_SUCCESS;
      }
      case ']':
        if (
          (state != CC_STATE_BEGIN && state != CC_STATE_BEGIN_AFTER_NEGATION) ||
          parser->pattern_bytes >= parser->pattern_bytes_end
        ) {
          out_token->type = TK_CHAR_CLASS_CLOSE;
          return NK_SUCCESS;
        }
        report_warning(
          parser,
          NK_WARN_LITERAL_RIGHT_BRACKET_IN_CHAR_CLASS,
          out_token->span_bytes,
          parser->pattern_bytes
        );
        break;
      case '\\':
      {
        const uint8_t* escape_bytes = parser->pattern_bytes - width;
        if (parser->pattern_bytes >= parser->pattern_bytes_end) {
          return NK_ERR_INCOMPLETE_ESCAPE;
        }

        int8_t width;
        uint32_t code;
        nk_error_t err = consume(parser, &width, &code);
        if (err != NK_SUCCESS) {
          return err;
        }

        err = lex_escaped_token_common(parser, escape_bytes, width, code, &retry, out_token);
        if (err != NK_SUCCESS) {
          return err;
        }
        if (retry) {
          continue;
        }
        return NK_SUCCESS;
      }
    }

    out_token->type = TK_CHAR_CLASS_LITERAL_CODE;
    out_token->data.code.value = code;
    out_token->data.code.code_bytes = out_token->span_bytes;
    out_token->data.code.code_bytes_end = parser->pattern_bytes;

    return NK_SUCCESS;
  }

  return NK_ERR_PARSER_BUG;  // unreachable
}

static inline nk_error_t lex_in_char_class(nk_parser_t* parser, token_t* out_token, lex_cc_state_t state) {
  nk_error_t err = lex_in_char_class_impl(parser, out_token, state);
  if (err != NK_SUCCESS) {
    // If an error location is not set yet, we set it to the current position for better error
    // reporting.
    if (parser->error_bytes == NULL) {
      parser->error_bytes = parser->pattern_bytes;
      parser->error_bytes_end = parser->pattern_bytes;
    }

    return err;
  }

  out_token->span_bytes_end = parser->pattern_bytes;
  return NK_SUCCESS;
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

static inline nk_error_t enter_parse_depth(nk_parser_t* parser) {
  parser->parse_depth++;
  if (parser->parse_depth > parser->limits.max_parse_depth) {
    set_error_span(parser, parser->pattern_bytes, parser->pattern_bytes);
    parser->parse_depth--;
    return NK_ERR_PARSE_DEPTH_LIMIT_EXCEEDED;
  }
  return NK_SUCCESS;
}

static inline void leave_parse_depth(nk_parser_t* parser) {
  parser->parse_depth--;
}

static nk_error_t parse_char_class_item(nk_parser_t* parser, const token_t* tok, nk_class_expr_t** out_expr_ptr);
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

static inline nk_char_name_ref_t char_name_ref_from_token(nk_parser_t* parser, const token_t* tok) {
  return (nk_char_name_ref_t){
    .name_buf = tok->data.char_name.name_buf,
    .name_offset = span_offset_from_bytes(parser, tok->data.char_name.name_bytes),
    .name_length = span_length_from_bytes(tok->data.char_name.name_bytes, tok->data.char_name.name_bytes_end),
  };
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

static nk_error_t parse_char_class_item_impl(nk_parser_t* parser, const token_t* tok, nk_class_expr_t** out_expr_ptr) {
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

  nk_class_expr_t* expr = NULL;
  nk_error_t err = alloc_class_expr(parser, NK_CLASS_EXPR_CODE, tok->span_bytes, tok->span_bytes_end, &expr);
  if (err != NK_SUCCESS) {
    return err;
  }

  switch (tok->type) {
    case TK_CODE:
    {
      nk_error_t err = ink_encode_code_check(parser->enc, tok->data.code.value);
      if (err != NK_SUCCESS) {
        set_error_span(parser, tok->data.code.code_bytes, tok->data.code.code_bytes_end);
        return err;
      }
      NARAKU_FALLTHROUGH;
    }
    case TK_CHAR_CLASS_LITERAL_CODE:
      expr->type = NK_CLASS_EXPR_CODE;
      expr->data.code.code = tok->data.code.value;
      break;
    case TK_CHAR_CLASS_LITERAL_HYPHEN:
      expr->type = NK_CLASS_EXPR_CODE;
      expr->data.code.code = '-';
      break;
    case TK_CHAR_NAME:
      expr->type = NK_CLASS_EXPR_CHAR_NAME;
      expr->data.char_name = char_name_ref_from_token(parser, tok);
      break;
    case TK_CHAR_TYPE:
      expr->type = NK_CLASS_EXPR_CHAR_TYPE;
      expr->data.char_type.char_type = tok->data.char_type.type;
      expr->data.char_type.is_positive = tok->data.char_type.is_positive;
      expr->data.char_type.is_ascii_only = parser->char_type_is_ascii_only;
      break;
    case TK_CHAR_PROP:
      expr->type = NK_CLASS_EXPR_CHAR_PROP;
      expr->data.char_prop.is_positive = tok->data.char_prop.is_positive;
      expr->data.char_prop.char_prop = 0;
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
static nk_error_t parse_char_class_operand_impl(nk_parser_t* parser, token_t* tok, nk_class_expr_t** out_expr_ptr) {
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

    err = lex_in_char_class(parser, tok, CC_STATE_HAS_RANGE_BEGIN);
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

      err = lex_in_char_class(parser, tok, CC_STATE_WAIT_RANGE_END);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (tok->type == TK_CHAR_CLASS_LITERAL_HYPHEN && tok->data.literal_hyphen.is_last) {
        report_warning(parser, NK_WARN_LITERAL_HYPHEN_AT_END_OF_CHAR_CLASS, tok->span_bytes, tok->span_bytes_end);
      }

      if (!is_char_class_range_end_token(begin_tok.type)) {
        set_error_span(parser, class_expr_span_bytes(parser, item), class_expr_span_end_bytes(parser, item));
        return NK_ERR_INVALID_CHAR_CLASS_RANGE;
      }

      token_type_t end_tok_type = tok->type;
      nk_class_expr_t* end_item = NULL;
      err = parse_char_class_item(parser, tok, &end_item);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (!is_char_class_range_end_token(end_tok_type)) {
        set_error_span(parser, class_expr_span_bytes(parser, end_item), class_expr_span_end_bytes(parser, end_item));
        return NK_ERR_INVALID_CHAR_CLASS_RANGE;
      }

      // An end of `\x{...}` is resolved later, with the order of the ends.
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

      err = lex_in_char_class(parser, tok, CC_STATE_WAIT_RANGE_BEGIN);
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
  nk_error_t err = lex_in_char_class(parser, &tok, CC_STATE_BEGIN);
  if (err != NK_SUCCESS) {
    return err;
  }

  bool is_negated = false;
  if (tok.type == TK_CHAR_CLASS_NEGATION) {
    is_negated = true;

    err = lex_in_char_class(parser, &tok, CC_STATE_BEGIN_AFTER_NEGATION);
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
    err = lex_in_char_class(parser, &tok, CC_STATE_WAIT_RANGE_BEGIN);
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
    set_error_span(parser, tok.span_bytes, tok.span_bytes_end);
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

static nk_error_t parse_char_class_item(nk_parser_t* parser, const token_t* tok, nk_class_expr_t** out_expr_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_char_class_item_impl(parser, tok, out_expr_ptr);
  leave_parse_depth(parser);
  return err;
}

static nk_error_t parse_char_class_operand(nk_parser_t* parser, token_t* tok, nk_class_expr_t** out_expr_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_char_class_operand_impl(parser, tok, out_expr_ptr);
  leave_parse_depth(parser);
  return err;
}

static nk_error_t
parse_char_class_body(nk_parser_t* parser, const uint8_t* char_class_open_span_bytes, nk_class_expr_t** out_expr_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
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
  node->base.span_offset = span_offset_from_bytes(parser, span_bytes);
  node->base.span_length = span_length_from_bytes(span_bytes, span_bytes_end);
}

static inline void set_node_span_from_token(nk_parser_t* parser, nk_node_t* node, const token_t* tok) {
  set_node_span_from_bytes(parser, node, tok->span_bytes, tok->span_bytes_end);
}

static inline const uint8_t* node_span_end_bytes(nk_parser_t* parser, const nk_node_t* node) {
  return parser->pattern_bytes_begin + node->base.span_offset + node->base.span_length;
}

static inline const uint8_t* node_span_begin_bytes(nk_parser_t* parser, const nk_node_t* node) {
  return parser->pattern_bytes_begin + node->base.span_offset;
}

static inline nk_error_t alloc_node(nk_parser_t* parser, nk_node_type_t type, nk_node_t** out_node_ptr) {
  nk_node_t* node = NULL;
  nk_error_t err = ink_arena_alloc(&parser->arena, sizeof(nk_node_t), (void**)&node);
  if (err != NK_SUCCESS) {
    return err;
  }
  node->base.type = type;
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

static nk_error_t parse_alt_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);
static nk_error_t parse_concat_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);
static nk_error_t parse_group_alt_body_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_child_node_ptr);
static nk_error_t parse_atom_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);
static nk_error_t parse_quantifier_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr);

typedef struct {
  bool is_extended_mode;
  bool is_ignore_case;
  bool dot_allows_newline;
  bool char_type_is_ascii_only;
  bool posix_char_class_is_ascii_only;
  nk_fold_flag_t fold_flags;
  bool class_sets;
  bool unicode_consistent;
  bool strict_escapes;
} parser_state_t;

static inline void parser_state_save(nk_parser_t* parser, parser_state_t* out_state) {
  out_state->is_extended_mode = parser->is_extended_mode;
  out_state->is_ignore_case = parser->is_ignore_case;
  out_state->dot_allows_newline = parser->dot_allows_newline;
  out_state->class_sets = parser->class_sets;
  out_state->unicode_consistent = parser->unicode_consistent;
  out_state->strict_escapes = parser->strict_escapes;
  out_state->char_type_is_ascii_only = parser->char_type_is_ascii_only;
  out_state->posix_char_class_is_ascii_only = parser->posix_char_class_is_ascii_only;
  out_state->fold_flags = parser->fold_flags;
}

static inline void parser_state_apply_option(nk_parser_t* parser, const token_t* tok) {
  parser->is_extended_mode = tok->data.option.is_extended_mode;
  parser->is_ignore_case = tok->data.option.is_ignore_case;
  parser->dot_allows_newline = tok->data.option.dot_allows_newline;
  parser->char_type_is_ascii_only = tok->data.option.char_type_is_ascii_only;
  parser->posix_char_class_is_ascii_only = tok->data.option.posix_char_class_is_ascii_only;
  parser->fold_flags = tok->data.option.fold_flags;
}

static inline void parser_state_restore(nk_parser_t* parser, const parser_state_t* state) {
  parser->is_extended_mode = state->is_extended_mode;
  parser->is_ignore_case = state->is_ignore_case;
  parser->dot_allows_newline = state->dot_allows_newline;
  parser->class_sets = state->class_sets;
  parser->unicode_consistent = state->unicode_consistent;
  parser->strict_escapes = state->strict_escapes;
  parser->char_type_is_ascii_only = state->char_type_is_ascii_only;
  parser->posix_char_class_is_ascii_only = state->posix_char_class_is_ascii_only;
  parser->fold_flags = state->fold_flags;
}

// Applies the switches at the head of the pattern or a group (e.g.,
// `(*class_sets)(*strict_escapes=off)`) to the parser, until the end of it
// (the caller restores the state). A switch elsewhere is an error of the atom.
static nk_error_t parse_switches(nk_parser_t* parser, token_t* tok) {
  while (tok->type == TK_SWITCH) {
    bool is_on = tok->data.switch_.is_on;
    switch (tok->data.switch_.kind) {
      case SWITCH_CLASS_SETS:
        parser->class_sets = is_on;
        break;
      case SWITCH_UNICODE_CONSISTENT:
        parser->unicode_consistent = is_on;
        break;
      case SWITCH_STRICT_ESCAPES:
        parser->strict_escapes = is_on;
        break;
    }

    nk_error_t err = lex(parser, tok);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

static nk_error_t parse_group_alt_body_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_child_node_ptr) {
  // The switches at the head of the group last until its end.
  parser_state_t saved_state;
  parser_state_save(parser, &saved_state);

  nk_error_t err = lex(parser, tok);
  if (err == NK_SUCCESS) {
    err = parse_switches(parser, tok);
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
    return NK_ERR_UNTERMINATED_GROUP;
  }

  *out_child_node_ptr = child_node;
  return NK_SUCCESS;
}

static nk_error_t parse_atom_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  const uint8_t* atom_span_bytes = tok->span_bytes;

  switch (tok->type) {
    case TK_LITERAL:
    {
      nk_node_t* literal_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_LITERAL, tok, &literal_node);
      if (err != NK_SUCCESS) {
        return err;
      }
      literal_node->literal.buf =
        (nk_pbuf_t){.type = NK_PBUF_VIEW, .bytes = tok->data.literal.bytes, .bytes_end = tok->data.literal.bytes_end};
      literal_node->literal.char_settings = current_char_settings(parser);
      *out_node_ptr = literal_node;
      break;
    }
    case TK_CODE:
    {
      nk_node_t* literal_node = NULL;
      nk_error_t err = alloc_node_from_token(parser, NK_NODE_TYPE_LITERAL, tok, &literal_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      uint32_t code = tok->data.code.value;
      uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
      size_t width;
      err = ink_encode_code(parser->enc, code, buf, sizeof(buf), &width);
      if (err != NK_SUCCESS) {
        set_error_span(parser, tok->data.code.code_bytes, tok->data.code.code_bytes_end);
        return err;
      }

      void* bytes = NULL;
      err = ink_arena_dup(&parser->arena, buf, width, &bytes);
      if (err != NK_SUCCESS) {
        return err;
      }

      literal_node->literal.buf = (nk_pbuf_t){
        .type = NK_PBUF_OWNED,
        .cap = width,
        .bytes = (const uint8_t*)bytes,
        .bytes_end = (const uint8_t*)bytes + width
      };
      literal_node->literal.char_settings = current_char_settings(parser);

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

      char_class_node->char_class.class_sets = parser->class_sets;
      char_class_node->char_class.char_settings = current_char_settings(parser);
      char_class_node->char_class.expr = expr;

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

      dot_node->dot.allows_newline = parser->dot_allows_newline;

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

      nk_assertion_type_t type = tok->data.assertion.type;
      assertion_node->assertion.type = type;
      assertion_node->assertion.charset_mode = current_charset_mode(parser);
      // The word characters of `\b` follow `a`, as the POSIX brackets.
      assertion_node->assertion.is_ascii_only =
        (type == NK_ASSERTION_TYPE_WORD_BOUNDARY || type == NK_ASSERTION_TYPE_NON_WORD_BOUNDARY) &&
        parser->posix_char_class_is_ascii_only;
      assertion_node->assertion.child = NULL;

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

      char_type_node->char_type.char_type = tok->data.char_type.type;
      char_type_node->char_type.is_positive = tok->data.char_type.is_positive;
      char_type_node->char_type.is_ascii_only = parser->char_type_is_ascii_only;
      char_type_node->char_type.char_settings = current_char_settings(parser);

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

      char_prop_node->char_prop.char_settings = current_char_settings(parser);
      char_prop_node->char_prop.class_sets = parser->class_sets;
      char_prop_node->char_prop.is_positive = tok->data.char_prop.is_positive;
      char_prop_node->char_prop.char_prop = 0;
      char_prop_node->char_prop.name_buf = tok->data.char_prop.name_buf;
      char_prop_node->char_prop.name_offset = span_offset_from_bytes(parser, tok->data.char_prop.name_bytes);
      char_prop_node->char_prop.name_length =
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

      char_name_node->char_name.char_settings = current_char_settings(parser);
      char_name_node->char_name.class_sets = parser->class_sets;
      char_name_node->char_name.name = char_name_ref_from_token(parser, tok);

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

      gc_node->grapheme_cluster.charset_mode = current_charset_mode(parser);
      *out_node_ptr = gc_node;
      break;
    }
    case TK_KEEP:
    {
      if (parser->lookbehind_depth > 0) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
        return NK_ERR_KEEP_IN_LOOKBEHIND;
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

      back_ref_node->back_ref.char_settings = current_char_settings(parser);
      back_ref_node->back_ref.target_kind = tok->data.back_ref.target_kind;
      if (tok->data.back_ref.target_kind == NK_REF_TARGET_KIND_NAME) {
        back_ref_node->back_ref.name_buf = tok->data.back_ref.name_buf;
      }
      back_ref_node->back_ref.capture_num = tok->data.back_ref.capture_num;
      back_ref_node->back_ref.resolved_capture_name_map_entry_index = SIZE_MAX;
      back_ref_node->back_ref.resolved_capture_num_count = 0;
      back_ref_node->back_ref.has_depth = tok->data.back_ref.has_depth;
      back_ref_node->back_ref.depth = tok->data.back_ref.depth;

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
      call_node->call.target_kind = tok->data.call.target_kind;
      if (tok->data.call.target_kind == NK_CALL_TARGET_KIND_NAME) {
        call_node->call.name_buf = tok->data.call.name_buf;
      }
      call_node->call.capture_num = tok->data.call.capture_num;
      call_node->call.resolved_capture_num = 0;

      *out_node_ptr = call_node;
      break;
    }
    case TK_GROUP_OPEN:
    {
      parser->num_capture_groups++;
      if (parser->num_capture_groups > parser->limits.max_capture_num) {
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

      capture_node->capture.child = child_node;
      capture_node->capture.has_name = false;
      capture_node->capture.capture_num = capture_num;

      *out_node_ptr = capture_node;
      break;
    }
    case TK_NAMED_GROUP_OPEN:
    {
      parser->has_named_captures = true;
      parser->num_capture_groups++;
      if (parser->num_capture_groups > parser->limits.max_capture_num) {
        return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
      }

      nk_pbuf_t name_buf = tok->data.named_group.name_buf;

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

      capture_node->capture.child = child_node;
      capture_node->capture.has_name = true;
      capture_node->capture.name_buf = name_buf;
      capture_node->capture.capture_num = 0;

      *out_node_ptr = capture_node;
      break;
    }
    case TK_LOOKAROUND_OPEN:
    {
      nk_assertion_type_t type = tok->data.assertion.type;
      bool is_lookbehind =
        type == NK_ASSERTION_TYPE_POSITIVE_LOOKBEHIND || type == NK_ASSERTION_TYPE_NEGATIVE_LOOKBEHIND;
      if (is_lookbehind) {
        parser->lookbehind_depth++;
      }
      nk_node_t* child_node = NULL;
      nk_error_t err = parse_group_alt_body(parser, tok, &child_node);
      if (is_lookbehind) {
        parser->lookbehind_depth--;
      }
      if (err != NK_SUCCESS) {
        return err;
      }

      nk_node_t* lookaround_node = NULL;
      err =
        alloc_node_from_bytes(parser, NK_NODE_TYPE_ASSERTION, atom_span_bytes, tok->span_bytes_end, &lookaround_node);
      if (err != NK_SUCCESS) {
        return err;
      }

      lookaround_node->assertion.type = type;
      lookaround_node->assertion.charset_mode = current_charset_mode(parser);
      lookaround_node->assertion.is_ascii_only = false;
      lookaround_node->assertion.child = child_node;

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

      atomic_node->atomic.child = child_node;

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

      absence_node->absence.child = child_node;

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

      parser_state_restore(parser, &saved_state);

      group_node->group.child = child_node;

      *out_node_ptr = group_node;
      break;
    }
    case TK_OPTION:
    {
      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);
      parser_state_apply_option(parser, tok);

      nk_error_t err = lex(parser, tok);
      if (err != NK_SUCCESS) {
        parser_state_restore(parser, &saved_state);
        return err;
      }

      nk_node_t* child_node = NULL;
      err = parse_alt(parser, tok, &child_node);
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

      parser_state_restore(parser, &saved_state);

      group_node->group.child = child_node;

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

      // The switches at the head of the group last until its end (both
      // branches).
      parser_state_t saved_state;
      parser_state_save(parser, &saved_state);

      nk_error_t err = lex(parser, tok);
      if (err == NK_SUCCESS) {
        err = parse_switches(parser, tok);
      }

      nk_node_t* yes_node = NULL;
      if (err == NK_SUCCESS) {
        err = parse_concat(parser, tok, &yes_node);
      }

      nk_node_t* no_node = NULL;
      if (err == NK_SUCCESS && tok->type == TK_ALT) {
        err = lex(parser, tok);
        if (err == NK_SUCCESS) {
          err = parse_concat(parser, tok, &no_node);
        }
      }
      parser_state_restore(parser, &saved_state);
      if (err != NK_SUCCESS) {
        return err;
      }

      if (tok->type != TK_GROUP_CLOSE) {
        set_error_span(parser, tok->span_bytes, tok->span_bytes);
        return NK_ERR_INVALID_CONDITIONAL_GROUP;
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

      conditional_node->conditional.target_kind = target_kind;
      if (target_kind == NK_REF_TARGET_KIND_NAME) {
        conditional_node->conditional.name_buf = name_buf;
      }
      conditional_node->conditional.capture_num = capture_num;
      conditional_node->conditional.resolved_capture_name_map_entry_index = SIZE_MAX;
      conditional_node->conditional.resolved_capture_num_count = 0;
      conditional_node->conditional.has_depth = has_depth;
      conditional_node->conditional.depth = depth;
      conditional_node->conditional.yes_child = yes_node;
      conditional_node->conditional.no_child = no_node;

      *out_node_ptr = conditional_node;
      break;
    }
    case TK_GROUP_CLOSE:
      return NK_ERR_UNMATCHED_CLOSE_PARENTHESIS;
    case TK_END:
      return NK_ERR_UNEXPECTED_END_OF_PATTERN;
    case TK_SWITCH:
      // Switches are read at the head of the pattern or a group (`parse_switches`).
      set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
      return NK_ERR_MISPLACED_SWITCH;
    default:
      return NK_ERR_PARSER_BUG;
  }

  nk_error_t err = lex(parser, tok);
  if (err != NK_SUCCESS) {
    *out_node_ptr = NULL;
    return err;
  }

  return NK_SUCCESS;
}

static nk_error_t parse_quantifier_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = parse_atom(parser, tok, out_node_ptr);
  if (err != NK_SUCCESS) {
    return err;
  }

  while (tok->type == TK_QUANTIFIER) {
    // An anchor or a lookaround cannot be repeated, even in a non-capturing
    // group (e.g., `^*`, `(?=a)*`, `(?:^)*`).
    const nk_node_t* target = *out_node_ptr;
    while (target->base.type == NK_NODE_TYPE_GROUP) {
      target = target->group.child;
    }
    if (target->base.type == NK_NODE_TYPE_ASSERTION) {
      *out_node_ptr = NULL;
      set_error_span(parser, tok->span_bytes, tok->span_bytes_end);
      return NK_ERR_QUANTIFIED_ASSERTION;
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

    quantifier_node->quantifier.child = *out_node_ptr;
    quantifier_node->quantifier.min = tok->data.quantifier.min;
    quantifier_node->quantifier.has_max = tok->data.quantifier.has_max;
    quantifier_node->quantifier.max = tok->data.quantifier.max;
    quantifier_node->quantifier.type = tok->data.quantifier.type;

    *out_node_ptr = quantifier_node;

    err = lex(parser, tok);
    if (err != NK_SUCCESS) {
      *out_node_ptr = NULL;
      return err;
    }
  }

  return NK_SUCCESS;
}

static nk_error_t parse_concat_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  if (tok->type == TK_ALT || tok->type == TK_GROUP_CLOSE || tok->type == TK_END) {
    nk_node_t* empty_node = NULL;
    nk_error_t err = alloc_node_from_bytes(parser, NK_NODE_TYPE_CONCAT, tok->span_bytes, tok->span_bytes, &empty_node);
    if (err != NK_SUCCESS) {
      return err;
    }
    empty_node->concat.children = NULL;
    empty_node->concat.children_len = 0;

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

  bool last_child_is_string = (*out_node_ptr)->base.type == NK_NODE_TYPE_LITERAL;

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

    if (concat_children[concat_children_len - 1]->base.type == NK_NODE_TYPE_LITERAL) {
      if (last_child_is_string) {
        nk_node_t* last_literal_node = concat_children[concat_children_len - 2];
        nk_node_t* new_literal_node = concat_children[concat_children_len - 1];

        nk_error_t err =
          ink_pbuf_append(&parser->arena, &last_literal_node->literal.buf, &new_literal_node->literal.buf);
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

  concat_node->concat.children = concat_children;
  concat_node->concat.children_len = concat_children_len;

  *out_node_ptr = concat_node;
  return NK_SUCCESS;
}

static nk_error_t parse_alt_impl(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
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
    err = lex(parser, tok);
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

  alt_node->alt.children = alt_children;
  alt_node->alt.children_len = alt_children_len;

  *out_node_ptr = alt_node;
  return NK_SUCCESS;
}

static nk_error_t parse_group_alt_body(nk_parser_t* parser, token_t* tok, nk_node_t** out_child_node_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_group_alt_body_impl(parser, tok, out_child_node_ptr);
  leave_parse_depth(parser);
  return err;
}

static nk_error_t parse_atom(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_atom_impl(parser, tok, out_node_ptr);
  leave_parse_depth(parser);
  return err;
}

static nk_error_t parse_quantifier(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_quantifier_impl(parser, tok, out_node_ptr);
  leave_parse_depth(parser);
  return err;
}

static nk_error_t parse_concat(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_concat_impl(parser, tok, out_node_ptr);
  leave_parse_depth(parser);
  return err;
}

static nk_error_t parse_alt(nk_parser_t* parser, token_t* tok, nk_node_t** out_node_ptr) {
  nk_error_t err = enter_parse_depth(parser);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_alt_impl(parser, tok, out_node_ptr);
  leave_parse_depth(parser);
  return err;
}

nk_error_t nk_parser_parse(nk_parser_t* parser, nk_node_t** out_node_ptr) {
  *out_node_ptr = NULL;

  token_t tok;
  nk_error_t err = lex(parser, &tok);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = parse_switches(parser, &tok);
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

  if (parser->in_unicode_escape_brace || tok.type != TK_END) {
    *out_node_ptr = NULL;

    if (parser->in_unicode_escape_brace) {
      return NK_ERR_UNCLOSED_UNICODE_ESCAPE_BRACE;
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
