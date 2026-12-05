// The state of a parser (`nk_parser_t`), shared by the parser
// (`nk_parser_parse`) and the light parser (`nk_prism_parse_regexp`): its
// initialization, its warnings, and its release.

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
  ink_arena_init(&out_parser->arena, options.limits.max_parse_arena_size);

  out_parser->pattern_bytes = pattern_bytes;

  out_parser->is_extended_mode = options.is_extended_mode;
  out_parser->is_ignore_case = options.is_ignore_case;
  out_parser->dot_allows_newline = options.dot_allows_newline;
  out_parser->char_type_is_ascii_only = options.char_type_is_ascii_only;
  out_parser->posix_char_class_is_ascii_only = options.posix_char_class_is_ascii_only;
  out_parser->case_fold = options.case_fold;
  out_parser->class_sets = options.class_sets;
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
