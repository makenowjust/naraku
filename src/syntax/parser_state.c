// The state of a parser (`nk_parser_t`), shared by the parser
// (`nk_parser_parse`) and the light parser (`nk_prism_parse_regexp`): its
// initialization, its warnings, the execution settings written at the head of
// the pattern, and its release.

#include <naraku/syntax.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/syntax.h>

#include <stdint.h>  // for SIZE_MAX

nk_error_t ink_parser_init(
  const nk_encoding_t* enc,
  nk_scheme_t scheme,
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_parser_options_t options,
  nk_parser_t* out_parser
) {
  if (!nk_case_fold_valid(options.case_fold)) {
    return NK_ERR_INVALID_CASE_FOLD;
  }
  out_parser->enc = enc;
  out_parser->scheme = scheme;
  out_parser->ascii_compatible = (nk_scheme_info(scheme)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  out_parser->pattern_bytes_begin = pattern_bytes;
  out_parser->pattern_bytes_end = pattern_bytes_end;

  out_parser->limits = options.limits;
  out_parser->stack_base = options.stack_base;
  out_parser->execution_settings = (nk_execution_settings_t){0};
  ink_arena_init(&out_parser->arena, options.limits.max_parse_arena_size);

  out_parser->pattern_bytes = pattern_bytes;

  out_parser->is_extended_mode = options.is_extended_mode;
  out_parser->is_ignore_case = options.is_ignore_case;
  out_parser->dot_allows_newline = options.dot_allows_newline;
  out_parser->char_type_is_ascii_only = options.char_type_is_ascii_only;
  out_parser->posix_char_class_is_ascii_only = options.posix_char_class_is_ascii_only;
  out_parser->case_fold = options.case_fold;
  out_parser->class_sets = options.class_sets;
  out_parser->string_escapes = options.string_escapes;
  out_parser->unicode_consistent = options.unicode_consistent;
  out_parser->strict_escapes = options.strict_escapes;
  out_parser->grapheme_cluster_boundaries = options.grapheme_cluster_boundaries;
  out_parser->strict_assertion_quantifiers = options.strict_assertion_quantifiers;
  out_parser->character_names = options.character_names;
  out_parser->possessive_intervals = options.possessive_intervals;

  out_parser->code_escape_brace_bytes = NULL;
  out_parser->code_escape_brace_bytes_end = NULL;
  out_parser->code_escape_max_digits = 0;
  out_parser->code_escape_is_unicode = false;
  out_parser->line_continuations_bytes = NULL;
  out_parser->num_capture_groups = 0;
  out_parser->parse_depth = 0;
  out_parser->lookaround_depth = 0;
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
  out_parser->recovers_errors = false;
  out_parser->has_given_up_code = false;
  out_parser->errors = NULL;
  out_parser->errors_len = 0;
  out_parser->errors_cap = 0;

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

nk_error_t ink_parser_add_error(nk_parser_t* parser, nk_error_t error, size_t offset, size_t length) {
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

static inline void lower_size(size_t* limit, size_t value) {
  if (value < *limit) {
    *limit = value;
  }
}

void ink_parser_write_setting(nk_parser_t* parser, nk_execution_setting_t setting, uint64_t value) {
  nk_execution_settings_t* settings = &parser->execution_settings;
  nk_pattern_limits_t* written = &settings->pattern_limits;
  nk_pattern_limits_t* limits = &parser->limits;
  settings->written |= (uint32_t)setting;
  switch (setting) {
    case NK_EXECUTION_SETTING_MAX_INTERVAL_BOUND:
      written->max_interval_bound = (uint32_t)value;
      lower_uint32(&limits->max_interval_bound, (uint32_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_PARSE_DEPTH:
      written->max_parse_depth = (uint32_t)value;
      lower_uint32(&limits->max_parse_depth, (uint32_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_PARSE_ARENA_SIZE:
      written->max_parse_arena_size = (size_t)value;
      lower_size(&limits->max_parse_arena_size, (size_t)value);
      lower_size(&parser->arena.size_limit, (size_t)value);
      break;
    case NK_EXECUTION_SETTING_MAX_PARSE_STACK_SIZE:
      written->max_parse_stack_size = (size_t)value;
      lower_size(&limits->max_parse_stack_size, (size_t)value);
      break;
    // The limit of compiling is kept for the compiler.
    case NK_EXECUTION_SETTING_MAX_NFA_SIZE:
      written->max_nfa_size = (size_t)value;
      lower_size(&limits->max_nfa_size, (size_t)value);
      break;
    // The limits of the matchings are only recorded.
    case NK_EXECUTION_SETTING_MAX_MATCH_STACK_SIZE:
      settings->match_limits.max_match_stack_size = (size_t)value;
      break;
    case NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE:
      settings->match_limits.max_memo_table_size = (size_t)value;
      break;
    case NK_EXECUTION_SETTING_MAX_DFA_CACHE_SIZE:
      settings->match_limits.max_dfa_cache_size = (size_t)value;
      break;
    case NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS:
      settings->match_limits.match_timeout_ns = value;
      break;
    case NK_EXECUTION_SETTING_MEMO_TABLE:
      settings->match_options.memo_table = (nk_memo_table_strategy_t)value;
      break;
    // The settings without a value are only their bits.
    case NK_EXECUTION_SETTING_NO_BACKTRACK:
    case NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE:
      break;
  }
}

const nk_parser_warning_t* nk_parser_warnings(const nk_parser_t* parser, size_t* out_len) {
  *out_len = parser->warnings_len;
  return parser->warnings;
}

const nk_execution_settings_t* nk_parser_execution_settings(const nk_parser_t* parser) {
  return &parser->execution_settings;
}

void nk_parser_free(nk_parser_t* parser) {
  ink_arena_free(&parser->arena);
  parser->capture_entries = NULL;
  parser->capture_entries_len = 0;
  parser->capture_entries_cap = 0;
  parser->capture_names_map = NULL;
}
