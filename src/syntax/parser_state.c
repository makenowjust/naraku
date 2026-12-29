// The state of a parser (`ink_parser_t`), shared by the parser and the light
// parser.

#include <naraku/syntax.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/allocator.h>
#include <naraku/internal/lex.h>
#include <naraku/internal/syntax.h>

#include <stdint.h>

// Memoization needs backtracking, which `(**no_backtrack)` takes away.
#define CONFLICTING_SETTINGS \
  ((uint32_t)NK_EXECUTION_SETTING_NO_BACKTRACK | (uint32_t)NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE)

static inline nk_error_t read_setting_switch(ink_parser_t* parser, const token_t* tok, bool at_pattern_head) {
  nk_error_t err;
  uint32_t setting = (uint32_t)tok->data.switch_.setting;
  nk_execution_setting_t specified = parser->execution_settings.specified;
  if (!at_pattern_head) {
    err = NK_ERR_MISPLACED_SWITCH;
  } else if (tok->data.switch_.kind == SWITCH_UNKNOWN_SETTING) {
    report_warning(parser, NK_WARN_UNKNOWN_IMPLEMENTATION_SETTING, tok->span_bytes, tok->span_bytes_len);
    return NK_SUCCESS;
  } else if (((specified | setting) & CONFLICTING_SETTINGS) == CONFLICTING_SETTINGS) {
    err = NK_ERR_CONFLICTING_EXECUTION_SETTINGS;
  } else {
    ink_parser_write_setting(parser, tok->data.switch_.setting, tok->data.switch_.setting_value);
    return NK_SUCCESS;
  }
  set_error_span(parser, tok->span_bytes, tok->span_bytes_len);
  return recover_from_error(parser, err);
}

// The caller restores the state at the end of the group. The switches of the
// execution settings are only at the head of the pattern.
nk_error_t ink_parse_switches(ink_parser_t* parser, token_t* tok, bool at_pattern_head) {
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
        parser->group.class_sets = is_on;
        break;
      case SWITCH_STRING_ESCAPES:
        parser->group.string_escapes = is_on;
        break;
      case SWITCH_UNICODE_CONSISTENT:
        parser->group.unicode_consistent = is_on;
        break;
      case SWITCH_STRICT_ESCAPES:
        parser->group.strict_escapes = is_on;
        break;
      case SWITCH_GRAPHEME_CLUSTER_BOUNDARIES:
        parser->group.grapheme_cluster_boundaries = is_on;
        break;
      case SWITCH_STRICT_ASSERTION_QUANTIFIERS:
        parser->group.strict_assertion_quantifiers = is_on;
        break;
      case SWITCH_CHARACTER_NAMES:
        parser->group.character_names = is_on;
        break;
      case SWITCH_POSSESSIVE_INTERVALS:
        parser->group.possessive_intervals = is_on;
        break;
      case SWITCH_STRICT_CLASS_RANGES:
        parser->group.strict_class_ranges = is_on;
        break;
      case SWITCH_CASE_FOLD:
        parser->group.case_fold.kind = tok->data.switch_.case_fold_kind;
        break;
      case SWITCH_CASE_FOLD_LOCALE:
        parser->group.case_fold.locale = tok->data.switch_.case_fold_locale;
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

nk_error_t ink_parser_init(
  const uint8_t* pattern_bytes,
  size_t pattern_bytes_len,
  const nk_encoding_t* enc,
  nk_scheme_t scheme,
  nk_parser_options_t options,
  ink_parser_t* out_parser
) {
  if (!nk_case_fold_valid(options.case_fold)) {
    return NK_ERR_INVALID_CASE_FOLD;
  }
  out_parser->enc = enc;
  ink_parser_set_scheme(out_parser, scheme);
  ink_parser_set_pattern(out_parser, pattern_bytes, pattern_bytes_len);

  out_parser->limits = options.limits;
  out_parser->stack_base = options.stack_base;
  out_parser->execution_settings = (nk_execution_settings_t){0};
  ink_arena_init(&out_parser->arena, options.limits.max_parse_arena_size);

  out_parser->group.extended_mode = options.extended_mode;
  out_parser->group.ignore_case = options.ignore_case;
  out_parser->group.dot_allows_newline = options.dot_allows_newline;
  out_parser->group.char_type_is_ascii_only = options.char_type_is_ascii_only;
  out_parser->group.posix_bracket_is_ascii_only = options.posix_bracket_is_ascii_only;
  out_parser->group.case_fold = options.case_fold;
  out_parser->group.class_sets = options.class_sets;
  out_parser->group.string_escapes = options.string_escapes;
  out_parser->group.unicode_consistent = options.unicode_consistent;
  out_parser->group.strict_escapes = options.strict_escapes;
  out_parser->group.grapheme_cluster_boundaries = options.grapheme_cluster_boundaries;
  out_parser->group.strict_assertion_quantifiers = options.strict_assertion_quantifiers;
  out_parser->group.character_names = options.character_names;
  out_parser->group.possessive_intervals = options.possessive_intervals;
  out_parser->group.strict_class_ranges = options.strict_class_ranges;

  out_parser->has_non_ascii_literal = false;
  out_parser->num_capture_groups = 0;
  out_parser->parse_depth = 0;
  out_parser->lookaround_depth = 0;
  out_parser->nodes = NULL;
  out_parser->nodes_len = 0;
  out_parser->nodes_cap = 0;
  out_parser->class_exprs = NULL;
  out_parser->class_exprs_len = 0;
  out_parser->class_exprs_cap = 0;
  out_parser->has_named_captures = false;
  out_parser->capture_entries = NULL;
  out_parser->capture_entries_len = 0;
  out_parser->capture_entries_cap = 0;
  out_parser->capture_names_map = NULL;

  out_parser->records_warnings = true;
  out_parser->warnings = NULL;
  out_parser->warnings_len = 0;
  out_parser->warnings_cap = 0;
  out_parser->warnings_error = NK_SUCCESS;

  out_parser->recovers_errors = false;
  out_parser->errors = NULL;
  out_parser->errors_cap = 0;

  return NK_SUCCESS;
}

nk_error_t ink_parser_add_warning(ink_parser_t* parser, nk_warning_t warning, size_t offset, size_t length) {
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

nk_error_t ink_parser_add_error(ink_parser_t* parser, nk_error_t error, size_t offset, size_t length) {
  if (parser->errors_len >= parser->errors_cap) {
    size_t new_cap = parser->errors_cap == 0 ? 4 : parser->errors_cap * 2;
    if (new_cap > SIZE_MAX / sizeof(nk_parser_error_t)) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    nk_error_t err = ink_arena_grow(
      &parser->arena,
      (void**)&parser->errors,
      parser->errors_cap * sizeof(nk_parser_error_t),
      new_cap * sizeof(nk_parser_error_t)
    );
    if (err != NK_SUCCESS) {
      return err;
    }
    parser->errors_cap = new_cap;
  }

  parser->errors[parser->errors_len++] = (nk_parser_error_t){
    .error = error,
    .offset = offset,
    .length = length,
  };
  return NK_SUCCESS;
}

static inline void lower_uint32(uint32_t* limit, uint32_t value) {
  if (value < *limit) {
    *limit = value;
  }
}

// The limit of the arena for the limit of all, as the arrays of the nodes and
// the expressions take their bytes out of it.
static inline size_t arena_limit_of(const ink_parser_t* parser, size_t limit) {
  size_t heap = ink_parser_heap_arrays_size(parser);
  return limit > heap ? limit - heap : 0;
}

static inline void lower_size(size_t* limit, size_t value) {
  if (value < *limit) {
    *limit = value;
  }
}

static inline uint64_t written_limit(bool again, uint64_t previous, uint64_t value) {
  return again && previous < value ? previous : value;
}

void ink_parser_write_setting(ink_parser_t* parser, nk_execution_setting_t setting, uint64_t value) {
  nk_execution_settings_t* settings = &parser->execution_settings;
  nk_pattern_limits_t* specified = &settings->pattern_limits;
  nk_match_limits_t* match_limits = &settings->match_limits;
  nk_pattern_limits_t* limits = &parser->limits;
  bool again = (settings->specified & setting) != 0;
  settings->specified |= setting;
  switch (setting) {
    case NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND:
      specified->max_interval_bound = (uint32_t)written_limit(again, specified->max_interval_bound, value);
      lower_uint32(&limits->max_interval_bound, (uint32_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_PARSE_DEPTH:
      specified->max_parse_depth = (uint32_t)written_limit(again, specified->max_parse_depth, value);
      lower_uint32(&limits->max_parse_depth, (uint32_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE:
      specified->max_parse_arena_size = (size_t)written_limit(again, specified->max_parse_arena_size, value);
      lower_size(&limits->max_parse_arena_size, (size_t)value);
      lower_size(&parser->arena.size_limit, arena_limit_of(parser, (size_t)value));
      break;
    case NK_EXECUTION_SETTING_MAX_PARSE_STACK_SIZE:
      specified->max_parse_stack_size = (size_t)written_limit(again, specified->max_parse_stack_size, value);
      lower_size(&limits->max_parse_stack_size, (size_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_NFA_SIZE:
      specified->max_nfa_size = (size_t)written_limit(again, specified->max_nfa_size, value);
      lower_size(&limits->max_nfa_size, (size_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_DFA_CACHE_SIZE:
      specified->max_dfa_cache_size = (size_t)written_limit(again, specified->max_dfa_cache_size, value);
      lower_size(&limits->max_dfa_cache_size, (size_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_PIKE_CACHE_SIZE:
      specified->max_pike_cache_size = (size_t)written_limit(again, specified->max_pike_cache_size, value);
      lower_size(&limits->max_pike_cache_size, (size_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_MATCH_STACK_SIZE:
      match_limits->max_match_stack_size = (size_t)written_limit(again, match_limits->max_match_stack_size, value);
      break;
    case NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE:
      match_limits->max_memo_table_size = (size_t)written_limit(again, match_limits->max_memo_table_size, value);
      break;
    case NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS:
      match_limits->match_timeout_ns = written_limit(again, match_limits->match_timeout_ns, value);
      break;
    case NK_EXECUTION_SETTING_MEMO_TABLE:
      settings->match_options.memo_table = (nk_memo_table_strategy_t)value;
      break;
    case NK_EXECUTION_SETTING_UPGRADE_LEN:
      settings->match_options.upgrade_len = (size_t)value;
      break;
    case NK_EXECUTION_SETTING_UPGRADE_TICKS:
      settings->match_options.upgrade_ticks = (size_t)value;
      break;
    case NK_EXECUTION_SETTING_NO_BACKTRACK:
    case NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE:
      break;
  }
}

const nk_parser_warning_t* ink_parser_warnings(const ink_parser_t* parser, size_t* out_len) {
  *out_len = parser->warnings_len;
  return parser->warnings;
}

const nk_execution_settings_t* ink_parser_execution_settings(const ink_parser_t* parser) {
  return &parser->execution_settings;
}

void ink_parser_free_nodes(ink_parser_t* parser) {
  size_t heap = ink_parser_heap_arrays_size(parser);
  parser->arena.size_limit = parser->arena.size_limit > SIZE_MAX - heap ? SIZE_MAX : parser->arena.size_limit + heap;
  if (parser->nodes != parser->inline_nodes) {
    NARAKU_XFREE_SIZED(parser->nodes, parser->nodes_cap * sizeof(ink_parse_node_t));
  }
  if (parser->class_exprs != parser->inline_class_exprs) {
    NARAKU_XFREE_SIZED(parser->class_exprs, parser->class_exprs_cap * sizeof(ink_parse_class_expr_t));
  }
  parser->nodes = NULL;
  parser->nodes_len = 0;
  parser->nodes_cap = 0;
  parser->class_exprs = NULL;
  parser->class_exprs_len = 0;
  parser->class_exprs_cap = 0;
}

void ink_parser_free(ink_parser_t* parser) {
  ink_parser_free_nodes(parser);
  ink_arena_free(&parser->arena);
  parser->capture_entries = NULL;
  parser->capture_entries_len = 0;
  parser->capture_entries_cap = 0;
  parser->capture_names_map = NULL;
}
