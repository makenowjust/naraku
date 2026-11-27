#include <internal/naraku_charset_internal.h>

#include "generated/string_props_unicode.gen.h"

// ============================================================================
//
// Properties of strings: static lists of strings, in Unicode code points for
// the encodings of Unicode codes, and in the codes of each consistent charset
// of the other encodings (the table of the charset, if it has some string).
//
// ============================================================================

// The list of no strings (`data` is never NULL).
static const uint32_t NO_STRINGS[1] = {0};

nk_error_t nk_encoding_string_prop_strings(
  const nk_encoding_t* enc,
  nk_charset_mode_t m,
  nk_string_prop_t string_prop,
  nk_strings_t* out_strings
) {
  if (string_prop < NK_MIN_STRING_PROP || string_prop > NK_MAX_STRING_PROP) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }
  bool unicode_codes = (nk_scheme_info(enc->scheme)->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  if (!unicode_codes && m != NK_CHARSET_CONSISTENT) {
    return NK_ERR_UNSUPPORTED_CHAR_PROPERTY;
  }

  // An encoding of Unicode codes has the Unicode charset in both modes. The
  // other charsets (a mapped charset, or the Unicode charset limited to ASCII,
  // where no string of emoji fits) have their own tables or none.
  const ink_charset_t* cs = m == NK_CHARSET_COMPAT ? enc->compat_charset : enc->consistent_charset;
  const ink_string_props_t* props = NULL;
  if (cs->kind == INK_CHARSET_KIND_UNICODE && !INK_CHARSET_UNICODE_IS_LIMITED(cs)) {
    props = &STRING_PROPS_UNICODE;
  } else if (cs->kind == INK_CHARSET_KIND_MAPPED) {
    props = cs->string_props;
  }
  if (props == NULL) {
    *out_strings = (nk_strings_t){.count = 0, .size = 0, .data = NO_STRINGS};
    return NK_SUCCESS;
  }

  if (string_prop == NK_MAX_STRING_PROP) {
    size_t count = 0;
    for (size_t p = 0; p < INK_STRING_PROP_PART_COUNT; p++) {
      count += props->counts[p];
    }
    *out_strings =
      (nk_strings_t){.count = count, .size = props->starts[INK_STRING_PROP_PART_COUNT], .data = props->data};
    return NK_SUCCESS;
  }
  uint32_t part = string_prop - NK_MIN_STRING_PROP;
  uint32_t start = props->starts[part];
  *out_strings = (nk_strings_t){
    .count = props->counts[part],
    .size = props->starts[part + 1] - start,
    .data = props->data + start,
  };
  return NK_SUCCESS;
}
