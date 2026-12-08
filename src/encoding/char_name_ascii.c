#include <naraku/internal/char_name.h>

#include <string.h>

#include "generated/char_names_ascii.h"

// UAX44-LM2: "ignore case, whitespace, underscore ('_'), and all medial
// hyphens except the hyphen in U+1180 HANGUL JUNGSEONG O-E".
bool ink_char_name_key(const uint8_t* name, size_t n, uint8_t* key, size_t cap, size_t* out_len) {
  size_t max_len = cap - INK_CHAR_NAME_KEY_PADDING;
  size_t len = 0;
  bool hyphen_at_kept = false;
  for (size_t i = 0; i < n; i++) {
    uint8_t c = name[i];
    if (c == ' ' || c == '_' || (c >= '\t' && c <= '\r')) {
      continue;
    }
    if (c == '-' && i > 0 && i + 1 < n && ink_char_name_is_alnum(name[i - 1]) && ink_char_name_is_alnum(name[i + 1])) {
      hyphen_at_kept = hyphen_at_kept || len == CHAR_NAME_HYPHEN_KEPT_AT;
      continue;
    }
    if (!ink_char_name_is_alnum(c) && c != '-') {
      return false;
    }
    if (len == max_len) {
      return false;
    }
    key[len++] = ink_char_name_to_lower(c);
  }
  static const char hyphen_kept_loose_key[] = CHAR_NAME_HYPHEN_KEPT_LOOSE_KEY;
  if (hyphen_at_kept && len == sizeof(hyphen_kept_loose_key) - 1 && memcmp(key, hyphen_kept_loose_key, len) == 0) {
    memmove(key + CHAR_NAME_HYPHEN_KEPT_AT + 1, key + CHAR_NAME_HYPHEN_KEPT_AT, len - CHAR_NAME_HYPHEN_KEPT_AT);
    key[CHAR_NAME_HYPHEN_KEPT_AT] = '-';
    len++;
  }
  memset(key + len, 0, INK_CHAR_NAME_KEY_PADDING);
  *out_len = len;
  return true;
}

bool ink_char_name_ascii_code(const uint8_t* key, size_t len, uint32_t* out_code) {
  size_t lo = 0;
  size_t hi = CHAR_NAME_ASCII_COUNT;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    const uint8_t* mid_key = (const uint8_t*)CHAR_NAME_ASCII_KEYS + CHAR_NAME_ASCII_KEY_STARTS[mid];
    size_t mid_len = (size_t)(CHAR_NAME_ASCII_KEY_STARTS[mid + 1] - CHAR_NAME_ASCII_KEY_STARTS[mid]);
    int order = memcmp(key, mid_key, len < mid_len ? len : mid_len);
    if (order == 0) {
      order = len < mid_len ? -1 : len > mid_len ? 1 : 0;
    }
    if (order == 0) {
      *out_code = CHAR_NAME_ASCII_CODES[mid];
      return true;
    }
    if (order < 0) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  return false;
}

bool ink_char_name_in_ascii(const uint8_t* name, size_t n) {
  uint8_t key[CHAR_NAME_ASCII_MAX_BYTES + INK_CHAR_NAME_KEY_PADDING];
  size_t len;
  uint32_t code;
  return ink_char_name_key(name, n, key, sizeof(key), &len) && ink_char_name_ascii_code(key, len, &code);
}
