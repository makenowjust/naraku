// The light parser with the encodings of Naraku, which the sources for prism
// do not have.

#include <naraku/syntax.h>
#include <naraku/internal/syntax.h>

static const nk_encoding_t* encoding_of(ink_pattern_encoding_t encoding, const nk_encoding_t* given) {
  switch (encoding) {
    case INK_PATTERN_ENCODING_NOT_FIXED:
      return &nk_encoding_us_ascii;
    case INK_PATTERN_ENCODING_UTF_8:
      return &nk_encoding_utf_8;
    case INK_PATTERN_ENCODING_ASCII_8BIT:
      return &nk_encoding_ascii_8bit;
    case INK_PATTERN_ENCODING_GIVEN:
      break;
  }
  return given;
}

nk_parse_light_result_t nk_parse_light(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  bool fixed_encoding,
  bool no_encoding,
  const nk_parse_light_callbacks_t* callbacks
) {
  const ink_light_encoding_options_t encoding_options = {.fixed_encoding = fixed_encoding, .no_encoding = no_encoding};
  ink_pattern_encoding_t encoding;
  nk_parse_light_result_t result = ink_parse_light_by_scheme(
    pattern_bytes,
    pattern_bytes_end,
    enc->scheme,
    options,
    &encoding_options,
    callbacks,
    &encoding
  );
  result.encoding = encoding_of(encoding, enc);
  result.fixed_encoding = result.error == NK_SUCCESS && encoding != INK_PATTERN_ENCODING_NOT_FIXED;
  return result;
}
