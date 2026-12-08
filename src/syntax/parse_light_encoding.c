// The light parser with the encodings of Naraku, apart from the sources for
// prism, which have no names of the characters.

#include <naraku/syntax.h>
#include <naraku/internal/syntax.h>

// The longest name that the lookup of `\N{...}` takes.
#define MAX_CHAR_NAME_BYTES 256

bool ink_char_name_in_ascii(const nk_pbuf_t* name_buf, bool string_escapes) {
  size_t len = (size_t)(name_buf->bytes_end - name_buf->bytes);
  if (len > MAX_CHAR_NAME_BYTES) {
    return false;
  }
  for (const uint8_t* p = name_buf->bytes; p < name_buf->bytes_end; p++) {
    if (*p >= 0x80) {
      return false;
    }
  }
  nk_char_name_t found;
  nk_error_t err =
    nk_encoding_char_name_lookup(&nk_encoding_us_ascii, NK_CHARSET_CONSISTENT, name_buf->bytes, len, &found);
  if (err != NK_SUCCESS || (found.kind == NK_CHAR_NAME_SEQUENCE && !string_escapes)) {
    return false;
  }
  for (uint32_t i = 1; i <= found.string[0]; i++) {
    if (found.string[i] >= 0x80) {
      return false;
    }
  }
  return true;
}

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
  const ink_light_encoding_options_t encoding_options = {
    .fixed_encoding = fixed_encoding,
    .no_encoding = no_encoding,
    .char_name_in_ascii = ink_char_name_in_ascii,
  };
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
