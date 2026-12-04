// The parse of the regexp literals for prism (include/naraku_prism.h), by the
// light parser of the syntax (src/syntax/parse_light.c) with the scheme of the
// encoding for prism alone.

#include <naraku_prism.h>
#include <internal/naraku_syntax_internal.h>

nk_prism_regexp_result_t nk_prism_parse_regexp(
  const nk_prism_encoding_t* enc,
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  nk_parser_options_t options,
  const nk_prism_regexp_callbacks_t* callbacks
) {
  nk_prism_regexp_result_t result = {0};
  nk_parser_t parser;
  result.error = ink_parser_init(NULL, enc->scheme, pattern_bytes, pattern_bytes_end, options, &parser);
  if (result.error != NK_SUCCESS) {
    return result;
  }

  parser.recovers_errors = callbacks != NULL && callbacks->error != NULL;
  result.error = ink_parse_light(&parser);
  if (result.error != NK_SUCCESS) {
    if (parser.error_bytes != NULL && parser.error_bytes >= pattern_bytes) {
      result.error_offset = (size_t)(parser.error_bytes - pattern_bytes);
      if (parser.error_bytes_end != NULL && parser.error_bytes_end >= parser.error_bytes) {
        result.error_length = (size_t)(parser.error_bytes_end - parser.error_bytes);
      }
    }
  } else {
    result.num_capture_groups = parser.num_capture_groups;
    result.has_named_captures = parser.has_named_captures;
  }

  if (parser.recovers_errors) {
    for (size_t i = 0; i < parser.errors_len; i++) {
      const nk_parser_error_t* e = &parser.errors[i];
      callbacks->error(callbacks->data, e->error, e->offset, e->length);
    }
  }
  if (callbacks != NULL && callbacks->warning != NULL) {
    for (size_t i = 0; i < parser.warnings_len; i++) {
      const nk_parser_warning_t* w = &parser.warnings[i];
      callbacks->warning(callbacks->data, w->warning, w->offset, w->length);
    }
  }
  if (result.error == NK_SUCCESS && callbacks != NULL && callbacks->named_capture != NULL) {
    for (size_t i = 0; i < parser.capture_entries_len; i++) {
      const nk_capture_entry_t* entry = &parser.capture_entries[i];
      callbacks->named_capture(
        callbacks->data,
        entry->name_buf.bytes,
        entry->name_buf.bytes_end,
        entry->name_offset,
        entry->name_length,
        entry->capture_nums,
        entry->capture_nums_len
      );
    }
  }

  nk_parser_free(&parser);
  return result;
}
