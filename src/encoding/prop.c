#include <naraku/internal/charset.h>

#include <naraku/internal/name_hash.h>

#include <string.h>  // for memcmp

#include "generated/name2prop.h"

// Looks up the normalized name by its hash slot, which has the only name of
// the table that it may be.
static nk_error_t lookup_name(const uint8_t* name, size_t n, uint16_t* out_value) {
  // 8 bytes of zeros after the name for its last word.
  uint8_t normalized[PROP_NAME_MAX_BYTES + 8];
  size_t len = 0;
  for (size_t i = 0; i < n; i++) {
    uint8_t c = name[i];
    if (c >= 0x80) {
      return NK_ERR_INVALID_CHAR_PROP_NAME;
    }
    // ASCII case, `_`, `-` and white space are ignored, as Ruby's names of
    // the properties and UAX44-LM3. White_Space in ASCII is U+0009..U+000D and
    // U+0020.
    if (c == '_' || c == '-' || c == ' ' || (c >= '\t' && c <= '\r')) {
      continue;
    }
    if (len == PROP_NAME_MAX_BYTES) {
      return NK_ERR_INVALID_CHAR_PROP_NAME;
    }
    normalized[len++] = (uint8_t)(c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c);
  }
  if (len == 0) {
    return NK_ERR_INVALID_CHAR_PROP_NAME;
  }
  memset(normalized + len, 0, 8);

  uint32_t slot = ink_name_hash_slot(
    ink_name_hash(normalized, len),
    PROP_NAME_DISPLACEMENTS,
    PROP_NAME_BUCKET_COUNT,
    PROP_NAME_SLOT_COUNT
  );
  uint32_t entry = PROP_NAME_SLOTS[slot];
  if ((entry & 63) != len || memcmp(PROP_NAME_POOL + (entry >> 6), normalized, len) != 0) {
    return NK_ERR_INVALID_CHAR_PROP_NAME;
  }
  *out_value = PROP_NAME_PROPS[slot];
  return NK_SUCCESS;
}

nk_error_t nk_prop_lookup(const uint8_t* name, size_t n, nk_char_prop_t* out_char_prop) {
  uint16_t value;
  nk_error_t err = lookup_name(name, n, &value);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (value >= NK_MIN_STRING_PROP) {
    return NK_ERR_INVALID_CHAR_PROP_NAME;
  }
  *out_char_prop = (nk_char_prop_t)value;
  return NK_SUCCESS;
}

nk_error_t nk_prop_name_lookup(const uint8_t* name, size_t n, nk_prop_name_t* out_prop) {
  uint16_t value;
  nk_error_t err = lookup_name(name, n, &value);
  if (err != NK_SUCCESS) {
    return err;
  }
  bool string = value >= NK_MIN_STRING_PROP;
  out_prop->kind = string ? NK_PROP_NAME_STRING : NK_PROP_NAME_CHAR;
  out_prop->char_prop = string ? 0 : (nk_char_prop_t)value;
  out_prop->string_prop = string ? (nk_string_prop_t)value : 0;
  return NK_SUCCESS;
}

bool ink_ranges_contain(const nk_ranges_t* ranges, uint32_t code) {
  size_t left = 0;
  size_t right = ranges->len;
  while (left < right) {
    size_t mid = left + (right - left) / 2;
    if (code < ranges->ranges[mid].first) {
      right = mid;
    } else if (code > ranges->ranges[mid].last) {
      left = mid + 1;
    } else {
      return true;
    }
  }
  return false;
}
