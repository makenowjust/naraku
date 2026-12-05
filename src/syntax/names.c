// The lookup of the names in a pattern: the properties of `\p{...}` and the
// characters of `\N{...}`. The parser leaves the names in the tree as they are
// written; these are for the stage after parsing, which resolves them by the
// charset of the encoding (with the data of the names of Unicode).

#include <naraku/syntax.h>
#include <naraku/internal/syntax.h>

// Converts a name (in the scheme of the pattern) into ASCII bytes for a
// lookup. False if it has a character out of ASCII or is too long.
static bool name_to_ascii(nk_scheme_t scheme, const nk_pbuf_t* name_buf, uint8_t* out, size_t cap, size_t* out_len) {
  size_t len = 0;
  const uint8_t* bytes = name_buf->bytes;
  while (bytes < name_buf->bytes_end) {
    nk_char_t r = nk_scheme_next(scheme, bytes, (size_t)(name_buf->bytes_end - bytes));
    if (r.status != NK_CHAR_VALID || r.code >= 0x80 || len >= cap) {
      return false;
    }
    out[len++] = (uint8_t)r.code;
    bytes += r.len;
  }
  *out_len = len;
  return true;
}

/**
 * Whether the name of the property `char_prop` may be used in `\p{...}` with the
 * charset of `mode` and the scheme `scheme` (as Ruby does):
 *
 * - The consistent mode, and the compat mode with a scheme of Unicode: all
 *   the names of Unicode (but Newline, which is internal).
 * - The compat mode with the schemes of the Japanese encodings
 *   (`NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES`): the POSIX names (but
 *   XPosixPunct, which is the internal property of `[[:punct:]]`), and Latin,
 *   Greek, Cyrillic, Hiragana, Katakana and Han.
 * - The compat mode with the other schemes: the POSIX names.
 */
static bool char_prop_name_allowed(nk_charset_mode_t mode, nk_scheme_t scheme, nk_char_prop_t char_prop) {
  if (char_prop > NK_MAX_CHAR_PROP) {
    return false;
  }
  nk_scheme_flag_t flags = nk_scheme_info(scheme)->flags;
  if (mode == NK_CHARSET_CONSISTENT || (flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0) {
    return char_prop != NK_CHAR_PROP_NEWLINE;
  }
  if (char_prop >= NK_CHAR_PROP_ALPHA && char_prop <= NK_CHAR_PROP_PUNCT) {
    return char_prop != NK_CHAR_PROP_XPOSIXPUNCT;
  }
  if ((flags & NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES) != 0) {
    return char_prop == NK_CHAR_PROP_SCRIPT_LATIN || char_prop == NK_CHAR_PROP_SCRIPT_GREEK ||
           char_prop == NK_CHAR_PROP_SCRIPT_CYRILLIC || char_prop == NK_CHAR_PROP_SCRIPT_HIRAGANA ||
           char_prop == NK_CHAR_PROP_SCRIPT_KATAKANA || char_prop == NK_CHAR_PROP_SCRIPT_HAN;
  }
  return false;
}

nk_error_t ink_lookup_prop_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool class_sets,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_prop_name_t* out_prop
) {
  uint8_t ascii_bytes[256];
  size_t ascii_bytes_len = 0;
  if (!name_to_ascii(enc->scheme, name_buf, ascii_bytes, sizeof(ascii_bytes), &ascii_bytes_len)) {
    return NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN;
  }

  nk_error_t err = nk_prop_name_lookup(ascii_bytes, ascii_bytes_len, out_prop);
  if (err == NK_ERR_INVALID_CHAR_PROP_NAME) {
    return NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN;
  }
  if (err != NK_SUCCESS) {
    return err;
  }

  if (out_prop->kind == NK_PROP_NAME_CHAR) {
    if (!char_prop_name_allowed(mode, enc->scheme, out_prop->char_prop)) {
      return NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN;
    }
    return NK_SUCCESS;
  }

  // A property of strings, only under both `(*string_escapes)` and
  // `(*class_sets)`, where the charset has its strings (static or built into a
  // cache: they are not needed here).
  if (!string_escapes) {
    return NK_ERR_STRING_ESCAPES_REQUIRED;
  }
  if (!class_sets) {
    return NK_ERR_CLASS_SETS_REQUIRED;
  }
  if (nk_encoding_string_prop_kind(enc, mode, out_prop->string_prop) == NK_PROP_UNSUPPORTED) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN;
  }
  return NK_SUCCESS;
}

nk_error_t ink_lookup_char_name(
  const nk_encoding_t* enc,
  nk_charset_mode_t mode,
  bool string_escapes,
  const nk_pbuf_t* name_buf,
  nk_char_name_t* out_char_name
) {
  uint8_t ascii_bytes[256];
  size_t ascii_bytes_len = 0;
  nk_error_t err = NK_ERR_INVALID_CHAR_NAME;
  if (name_to_ascii(enc->scheme, name_buf, ascii_bytes, sizeof(ascii_bytes), &ascii_bytes_len)) {
    err = nk_encoding_char_name_lookup(enc, mode, ascii_bytes, ascii_bytes_len, out_char_name);
  }

  switch (err) {
    case NK_SUCCESS:
      break;
    case NK_ERR_INVALID_CHAR_NAME:
      return NK_ERR_INVALID_CHAR_NAME_IN_PATTERN;
    case NK_ERR_CHAR_NAME_NOT_IN_ENCODING:
      return NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN;
    case NK_ERR_UNSUPPORTED_ENCODING:
      // The compat charset of a non-Unicode encoding has no mapping to Unicode.
      return NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN;
    default:
      return err;
  }

  // A named character sequence (two or more characters), only under `(*string_escapes)`.
  if (out_char_name->kind == NK_CHAR_NAME_SEQUENCE && !string_escapes) {
    return NK_ERR_STRING_ESCAPES_REQUIRED;
  }
  return NK_SUCCESS;
}
