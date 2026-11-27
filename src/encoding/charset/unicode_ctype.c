// The Unicode charset and its table of the bits of the POSIX bracket classes
// and the like (the cprops 0..15, one lookup per code): the part of the
// Unicode charset without the ranges of the properties and the case mapping
// (in src/encoding/charset/unicode.c).

#include <internal/naraku_charset_internal.h>

#include "generated/ctype_unicode.gen.h"

const ink_charset_t ink_charset_unicode = {
  .format_version = INK_CHARSET_FORMAT_VERSION,
  .kind = INK_CHARSET_KIND_UNICODE,
  .unicode_codes = true,
  .scheme = NK_SCHEME_UTF_8,
  .prop_count = 0,
  .props = NULL,
  .fold_count = 0,
  .folds = NULL,
  .unfold_count = 0,
  .unfolds = NULL,
  .max_code = 0x10FFFF,
};

// The codes 0x00..0x7F of the Unicode charset. Its codes are those of
// US-ASCII and ASCII-8BIT (ASCII-8BIT's 0x80..0xFF are bytes out of it).
const ink_charset_t ink_charset_unicode_ascii = {
  .format_version = INK_CHARSET_FORMAT_VERSION,
  .kind = INK_CHARSET_KIND_UNICODE,
  .unicode_codes = true,
  .scheme = NK_SCHEME_US_ASCII,
  .prop_count = 0,
  .props = NULL,
  .fold_count = 0,
  .folds = NULL,
  .unfold_count = 0,
  .unfolds = NULL,
  .max_code = 0x7F,
};

// The ctype cprops are 0..15 (a compile-time check).
typedef char
  ctype_cprops_are_0_to_15[(NK_CHAR_PROP_NEWLINE == 0 && NK_CHAR_PROP_PUNCT == INK_CTYPE_CPROP_COUNT - 1) ? 1 : -1];

bool ink_charset_unicode_has_ctype(uint32_t code, nk_char_prop_t cprop) {
  return code < 0x110000 && ((unicode_ctype_bits(code) >> cprop) & 1) != 0;
}
