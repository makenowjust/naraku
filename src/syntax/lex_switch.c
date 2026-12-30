#include <naraku/internal/syntax/lex_tokens.h>

#include <string.h>

// A code out of ASCII or a word too long makes it unknown.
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

static int switch_value_index(const char* value, size_t len, bool fits, const char* const* names, size_t name_count) {
  for (size_t i = 0; i < name_count; i++) {
    if (ascii_word_equals(value, len, fits, names[i])) {
      return (int)i;
    }
  }
  return -1;
}

typedef enum {
  SETTING_VALUE_NONE,
  SETTING_VALUE_COUNT,    // decimal digits of a `uint32_t`
  SETTING_VALUE_SIZE,     // decimal digits of a `size_t`
  SETTING_VALUE_SECONDS,  // seconds above 0, as nanoseconds of a `uint64_t`
  SETTING_VALUE_MEMO_TABLE_STRATEGY,
} setting_value_kind_t;

typedef struct {
  const char* name;
  nk_execution_setting_t setting;
  bool is_implementation;
  setting_value_kind_t value_kind;
} setting_switch_t;

static const setting_switch_t SETTING_SWITCHES[] = {
  {"max_interval_bound", NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND, false, SETTING_VALUE_COUNT},
  {"max_parse_depth", NK_EXECUTION_SETTING_MAX_PARSE_DEPTH, false, SETTING_VALUE_COUNT},
  {"timeout", NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS, false, SETTING_VALUE_SECONDS},
  {"max_parse_arena_size", NK_EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE, true, SETTING_VALUE_SIZE},
  {"max_parse_stack_size", NK_EXECUTION_SETTING_MAX_PARSE_STACK_SIZE, true, SETTING_VALUE_SIZE},
  {"max_nfa_size", NK_EXECUTION_SETTING_MAX_NFA_SIZE, true, SETTING_VALUE_SIZE},
  {"max_match_stack_size", NK_EXECUTION_SETTING_MAX_MATCH_STACK_SIZE, true, SETTING_VALUE_SIZE},
  {"max_memo_table_size", NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE, true, SETTING_VALUE_SIZE},
  {"max_dfa_cache_size", NK_EXECUTION_SETTING_MAX_DFA_CACHE_SIZE, true, SETTING_VALUE_SIZE},
  {"max_pike_cache_size", NK_EXECUTION_SETTING_MAX_PIKE_CACHE_SIZE, true, SETTING_VALUE_SIZE},
  {"no_backtrack", NK_EXECUTION_SETTING_NO_BACKTRACK, true, SETTING_VALUE_NONE},
  {"must_be_memoizable", NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE, true, SETTING_VALUE_NONE},
  {"memo_table", NK_EXECUTION_SETTING_MEMO_TABLE, true, SETTING_VALUE_MEMO_TABLE_STRATEGY},
  {"upgrade_len", NK_EXECUTION_SETTING_UPGRADE_LEN, true, SETTING_VALUE_SIZE},
  {"upgrade_ticks", NK_EXECUTION_SETTING_UPGRADE_TICKS, true, SETTING_VALUE_SIZE},
};

static const char* const MEMO_TABLE_STRATEGY_NAMES[] = {"auto", "keep_all", "evict", "none"};
static const nk_memo_table_strategy_t MEMO_TABLE_STRATEGY_VALUES[] = {
  NK_MEMO_TABLE_STRATEGY_AUTO,
  NK_MEMO_TABLE_STRATEGY_KEEP_ALL,
  NK_MEMO_TABLE_STRATEGY_EVICT,
  NK_MEMO_TABLE_STRATEGY_NONE,
};

#define SETTING_SWITCH_COUNT (sizeof(SETTING_SWITCHES) / sizeof(SETTING_SWITCHES[0]))

#define NANOSECONDS_PER_SECOND 1000000000u
#define SECONDS_FRACTION_MAX_DIGITS 9

// The value of a switch read as a number, a character at a time. The value may
// be of any length.
typedef struct {
  uint64_t integer;
  size_t integer_digits;
  bool integer_overflows;
  bool has_point;
  uint32_t fraction;  // the first `SECONDS_FRACTION_MAX_DIGITS` digits after `.`
  size_t fraction_digits;
  bool is_malformed;
} switch_number_t;

static void switch_number_append(switch_number_t* num, uint32_t code) {
  if (code == '.' && !num->has_point) {
    num->has_point = true;
  } else if (!is_decimal_digit(code)) {
    num->is_malformed = true;
  } else if (num->has_point) {
    if (num->fraction_digits < SECONDS_FRACTION_MAX_DIGITS) {
      num->fraction = num->fraction * 10 + (code - '0');
    }
    num->fraction_digits++;
  } else {
    uint32_t digit = code - '0';
    if (num->integer > (UINT64_MAX - digit) / 10) {
      num->integer_overflows = true;
    } else {
      num->integer = num->integer * 10 + digit;
    }
    num->integer_digits++;
  }
}

// Returns whether the value is right. The caller reads a value that is a name.
static bool
setting_switch_value(const setting_switch_t* sw, bool has_value, const switch_number_t* num, uint64_t* out_value) {
  if (sw->value_kind == SETTING_VALUE_NONE) {
    return !has_value;
  }
  if (!has_value || num->is_malformed || num->integer_digits == 0 || num->integer_overflows) {
    return false;
  }
  uint64_t value = num->integer;
  uint64_t max_value = UINT64_MAX;
  switch (sw->value_kind) {
    case SETTING_VALUE_SECONDS:
    {
      if (num->has_point && (num->fraction_digits == 0 || num->fraction_digits > SECONDS_FRACTION_MAX_DIGITS)) {
        return false;
      }
      uint32_t fraction = num->fraction;
      for (size_t i = num->fraction_digits; i < SECONDS_FRACTION_MAX_DIGITS; i++) {
        fraction *= 10;
      }
      if (value > (UINT64_MAX - fraction) / NANOSECONDS_PER_SECOND) {
        return false;
      }
      value = value * NANOSECONDS_PER_SECOND + fraction;
      if (value == 0) {
        return false;
      }
      *out_value = value;
      return true;
    }
    case SETTING_VALUE_COUNT:
      max_value = UINT32_MAX;
      break;
    case SETTING_VALUE_SIZE:
      max_value = SIZE_MAX;
      break;
    case SETTING_VALUE_NONE:
    case SETTING_VALUE_MEMO_TABLE_STRATEGY:
      return false;
  }
  if (num->has_point || value > max_value) {
    return false;
  }
  *out_value = value;
  return true;
}

/**
 * The value of a setting of the implementation of an unknown name is any text
 * until `)`. Only `(` followed by `*` is a switch, also under `x`.
 */
nk_error_t ink_lex_switch(ink_parser_t* parser, const uint8_t* switch_begin, token_t* out_token) {
  char name[32];
  size_t name_len = 0;
  bool name_fits = true;
  char value[8];
  size_t value_len = 0;
  bool value_fits = true;
  switch_number_t value_number = {0};
  bool has_value = false;
  bool is_name = true;

  bool is_implementation = false;
  if (!is_at_end(parser)) {
    int8_t width;
    uint32_t code;
    nk_error_t err = peek(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }
    if (code == '*') {
      parser->pattern_bytes_cursor += width;
      is_implementation = true;
    }
  }

  const uint8_t* name_bytes = parser->pattern_bytes_cursor;
  size_t name_bytes_len = 0;
  const uint8_t* value_bytes = NULL;
  const uint8_t* close_bytes = NULL;

  while (close_bytes == NULL) {
    if (is_at_end(parser)) {
      set_error_span(parser, switch_begin, ink_bytes_len(switch_begin, name_bytes));
      return NK_ERR_UNTERMINATED_SWITCH;
    }

    int8_t width;
    uint32_t code;
    nk_error_t err = consume(parser, &width, &code);
    if (err != NK_SUCCESS) {
      return err;
    }

    if (code == ')') {
      close_bytes = parser->pattern_bytes_cursor - width;
    } else if (code == '=' && !has_value) {
      has_value = true;
      name_bytes_len = ink_bytes_len(name_bytes, parser->pattern_bytes_cursor - width);
      value_bytes = parser->pattern_bytes_cursor;
    } else if (has_value) {
      append_ascii_word(value, sizeof(value), &value_len, &value_fits, code);
      switch_number_append(&value_number, code);
    } else {
      append_ascii_word(name, sizeof(name), &name_len, &name_fits, code);
      is_name = is_name && (is_ascii_alnum(code) || code == '_');
    }
  }
  if (!has_value) {
    name_bytes_len = ink_bytes_len(name_bytes, close_bytes);
  }
  // Not only line continuations.
  is_name = is_name && name_len > 0;

  // In the order of their enumerations.
  static const char* const case_fold_kinds[] = {"full", "simple"};
  static const char* const case_fold_locales[] = {"none", "tr", "az", "lt", "ascii"};
  static const nk_case_fold_locale_t case_fold_locale_values[] = {
    NK_CASE_FOLD_LOCALE_NONE,
    NK_CASE_FOLD_LOCALE_TURKIC,
    NK_CASE_FOLD_LOCALE_TURKIC,
    NK_CASE_FOLD_LOCALE_LITHUANIAN,
    NK_CASE_FOLD_LOCALE_ASCII,
  };

  const setting_switch_t* setting_switch = NULL;
  for (size_t i = 0; i < SETTING_SWITCH_COUNT; i++) {
    if (ascii_word_equals(name, name_len, name_fits, SETTING_SWITCHES[i].name)) {
      setting_switch = &SETTING_SWITCHES[i];
      break;
    }
  }

  switch_kind_t kind;
  if (setting_switch != NULL) {
    kind = SWITCH_SETTING;
  } else if (ascii_word_equals(name, name_len, name_fits, "class_sets")) {
    kind = SWITCH_CLASS_SETS;
  } else if (ascii_word_equals(name, name_len, name_fits, "string_escapes")) {
    kind = SWITCH_STRING_ESCAPES;
  } else if (ascii_word_equals(name, name_len, name_fits, "unicode_consistent")) {
    kind = SWITCH_UNICODE_CONSISTENT;
  } else if (ascii_word_equals(name, name_len, name_fits, "strict_escapes")) {
    kind = SWITCH_STRICT_ESCAPES;
  } else if (ascii_word_equals(name, name_len, name_fits, "grapheme_cluster_boundaries")) {
    kind = SWITCH_GRAPHEME_CLUSTER_BOUNDARIES;
  } else if (ascii_word_equals(name, name_len, name_fits, "strict_assertion_quantifiers")) {
    kind = SWITCH_STRICT_ASSERTION_QUANTIFIERS;
  } else if (ascii_word_equals(name, name_len, name_fits, "character_names")) {
    kind = SWITCH_CHARACTER_NAMES;
  } else if (ascii_word_equals(name, name_len, name_fits, "possessive_intervals")) {
    kind = SWITCH_POSSESSIVE_INTERVALS;
  } else if (ascii_word_equals(name, name_len, name_fits, "strict_class_ranges")) {
    kind = SWITCH_STRICT_CLASS_RANGES;
  } else if (ascii_word_equals(name, name_len, name_fits, "case_fold")) {
    kind = SWITCH_CASE_FOLD;
  } else if (ascii_word_equals(name, name_len, name_fits, "case_fold_locale")) {
    kind = SWITCH_CASE_FOLD_LOCALE;
  } else {
    kind = SWITCH_UNDEFINED;
  }

  // A setting of the implementation of an unknown name is ignored, but not one
  // that is no name. A known name in the other form is an error, so that a
  // switch of the specification is never ignored.
  bool is_known = kind != SWITCH_UNDEFINED;
  bool is_implementation_name = setting_switch != NULL && setting_switch->is_implementation;
  if (!is_known && is_implementation && is_name) {
    kind = SWITCH_UNKNOWN_SETTING;
  } else if (!is_known || is_implementation_name != is_implementation) {
    set_error_span(parser, name_bytes, name_bytes_len);
    nk_error_t err = recover_from_error(parser, is_known ? NK_ERR_WRONG_SWITCH_FORM : NK_ERR_UNDEFINED_SWITCH);
    if (err != NK_SUCCESS) {
      return err;
    }
    kind = SWITCH_UNDEFINED;
  }

  bool is_valid_value;
  int index = -1;
  uint64_t setting_value = 0;
  switch (kind) {
    case SWITCH_SETTING:
      if (setting_switch->value_kind == SETTING_VALUE_MEMO_TABLE_STRATEGY) {
        index = switch_value_index(
          value,
          value_len,
          value_fits,
          MEMO_TABLE_STRATEGY_NAMES,
          sizeof(MEMO_TABLE_STRATEGY_NAMES) / sizeof(MEMO_TABLE_STRATEGY_NAMES[0])
        );
        is_valid_value = has_value && index >= 0;
        if (is_valid_value) {
          setting_value = (uint64_t)MEMO_TABLE_STRATEGY_VALUES[index];
        }
      } else {
        is_valid_value = setting_switch_value(setting_switch, has_value, &value_number, &setting_value);
      }
      break;
    case SWITCH_CASE_FOLD:
      index = switch_value_index(
        value,
        value_len,
        value_fits,
        case_fold_kinds,
        sizeof(case_fold_kinds) / sizeof(case_fold_kinds[0])
      );
      is_valid_value = has_value && index >= 0;
      break;
    case SWITCH_CASE_FOLD_LOCALE:
      index = switch_value_index(
        value,
        value_len,
        value_fits,
        case_fold_locales,
        sizeof(case_fold_locales) / sizeof(case_fold_locales[0])
      );
      is_valid_value = has_value && index >= 0;
      break;
    case SWITCH_UNKNOWN_SETTING:
    case SWITCH_UNDEFINED:
      is_valid_value = true;
      break;
    default:
      is_valid_value = !has_value || ascii_word_equals(value, value_len, value_fits, "off");
      break;
  }
  if (!is_valid_value) {
    if (has_value) {
      set_error_span(parser, value_bytes, ink_bytes_len(value_bytes, close_bytes));
    } else {
      set_error_span(parser, name_bytes, name_bytes_len);
    }
    nk_error_t err = recover_from_error(parser, NK_ERR_INVALID_SWITCH_VALUE);
    if (err != NK_SUCCESS) {
      return err;
    }
    kind = SWITCH_UNDEFINED;
  }

  out_token->type = TK_SWITCH;
  out_token->data.switch_.kind = kind;
  out_token->data.switch_.is_on = !has_value;
  out_token->data.switch_.case_fold_kind = kind == SWITCH_CASE_FOLD ? (nk_case_fold_kind_t)index : NK_CASE_FOLD_FULL;
  out_token->data.switch_.case_fold_locale =
    kind == SWITCH_CASE_FOLD_LOCALE ? case_fold_locale_values[index] : NK_CASE_FOLD_LOCALE_NONE;
  out_token->data.switch_.setting = kind == SWITCH_SETTING ? setting_switch->setting : (nk_execution_setting_t)0;
  out_token->data.switch_.setting_value = setting_value;
  return NK_SUCCESS;
}
