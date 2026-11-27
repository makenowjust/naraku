#include <naraku_charset_internal.h>

#include ".gen/name2cprop.gen.h"

nk_error_t nk_prop_lookup(const uint8_t* name, size_t n, nk_cprop_t* out_cprop) {
  uint8_t normalized[CPROP_NAME_MAX_BYTES];
  size_t normalized_len = 0;

  for (size_t i = 0; i < n; i++) {
    uint8_t c = name[i];
    if (c >= 0x80) {
      return NK_ERR_INVALID_CHAR_PROP_NAME;
    }
    if (c == '_' || c == '-' || c == ' ') {
      continue;
    }
    if (normalized_len >= CPROP_NAME_MAX_BYTES) {
      return NK_ERR_INVALID_CHAR_PROP_NAME;
    }
    normalized[normalized_len++] = (uint8_t)(c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c);
  }

  const struct name2cprop_entry* entry = name2cprop_lookup((const char*)normalized, (unsigned int)normalized_len);
  if (entry == NULL) {
    return NK_ERR_INVALID_CHAR_PROP_NAME;
  }

  *out_cprop = (nk_cprop_t)entry->cprop;
  return NK_SUCCESS;
}

bool nk_prop_escape_allowed(nk_scheme_t s, nk_charset_mode_t m, nk_cprop_t cprop) {
  if (cprop > NK_MAX_CPROP) {
    return false;
  }
  nk_scheme_flag_t flags = nk_scheme_info(s)->flags;
  // The consistent charsets, and the compat charsets of the schemes of
  // Unicode: all the names of Unicode (but Newline, which is internal).
  if (m == NK_CHARSET_CONSISTENT || (flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0) {
    return cprop != NK_CPROP_NEWLINE;
  }
  // The other compat charsets: the POSIX names (but XPosixPunct, which is
  // internal: `[[:punct:]]` of the non-Unicode encodings), and the names of
  // the Japanese scripts for the schemes of the Japanese encodings.
  if (cprop >= NK_CPROP_ALPHA && cprop <= NK_CPROP_PUNCT) {
    return cprop != NK_CPROP_XPOSIXPUNCT;
  }
  if ((flags & NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES) != 0) {
    return cprop == NK_CPROP_SCRIPT_LATIN || cprop == NK_CPROP_SCRIPT_GREEK || cprop == NK_CPROP_SCRIPT_CYRILLIC ||
           cprop == NK_CPROP_SCRIPT_HIRAGANA || cprop == NK_CPROP_SCRIPT_KATAKANA || cprop == NK_CPROP_SCRIPT_HAN;
  }
  return false;
}

bool nk_ranges_contain(const uint32_t* intervals, size_t len, uint32_t code) {
  size_t left = 0;
  size_t right = len;
  while (left < right) {
    size_t mid = left + (right - left) / 2;
    if (code < intervals[mid * 2]) {
      right = mid;
    } else if (code > intervals[mid * 2 + 1]) {
      left = mid + 1;
    } else {
      return true;
    }
  }
  return false;
}
