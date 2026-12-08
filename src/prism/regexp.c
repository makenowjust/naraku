#include <naraku_prism.h>
#include <naraku/internal/syntax.h>

static const nk_prism_encoding_t* encoding_of(ink_pattern_encoding_t encoding, const nk_prism_encoding_t* given) {
  switch (encoding) {
    case INK_PATTERN_ENCODING_NOT_FIXED:
      return &nk_prism_encoding_us_ascii;
    case INK_PATTERN_ENCODING_UTF_8:
      return &nk_prism_encoding_utf_8;
    case INK_PATTERN_ENCODING_ASCII_8BIT:
      return &nk_prism_encoding_ascii_8bit;
    case INK_PATTERN_ENCODING_GIVEN:
      break;
  }
  return given;
}

nk_prism_regexp_result_t nk_prism_parse_regexp(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_prism_encoding_t* enc,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding,
  const nk_prism_regexp_callbacks_t* callbacks
) {
  nk_parse_light_callbacks_t light_callbacks = {0};
  if (callbacks != NULL) {
    light_callbacks = (nk_parse_light_callbacks_t){
      .data = callbacks->data,
      .warning = callbacks->warning,
      .named_capture = callbacks->named_capture,
      .error = callbacks->error,
    };
  }
  const ink_light_encoding_options_t encoding_options = {.fixed_encoding = fixed_encoding, .no_encoding = no_encoding};
  ink_pattern_encoding_t encoding;
  nk_parse_light_result_t result = ink_parse_light_by_scheme(
    pattern_bytes,
    pattern_bytes_end,
    enc->scheme,
    options,
    &encoding_options,
    &light_callbacks,
    &encoding
  );
  return (nk_prism_regexp_result_t){
    .error = result.error,
    .error_offset = result.error_offset,
    .error_length = result.error_length,
    .num_capture_groups = result.num_capture_groups,
    .has_named_captures = result.has_named_captures,
    .encoding = encoding_of(encoding, enc),
    .fixed_encoding = result.error == NK_SUCCESS && encoding != INK_PATTERN_ENCODING_NOT_FIXED,
  };
}
