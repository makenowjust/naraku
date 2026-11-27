#include <naraku_charset_internal.h>

#include "../generated/name2cprop.gen.h"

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
