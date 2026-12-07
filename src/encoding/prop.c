#include <naraku/internal/charset.h>

#include <naraku/internal/name_hash.h>

#include <string.h>  // for memcmp

#include "generated/name2prop.h"

// The name is looked up in the table of rakelib/generators/unicode_tables.rb
// (the names of the properties of characters and of strings): it is
// normalized (a name longer than the longest one stops there), and the slot of
// its hash (`ink_name_hash_slot`) has the only name of the table that it may
// be.

// Looks up the name in the table, and writes the property of its slot (a
// property of strings from NK_MIN_STRING_PROP).
static nk_error_t lookup_name(const uint8_t* name, size_t n, uint16_t* out_value) {
  // The normalized name, and 8 bytes of zeros after it (for its last word).
  uint8_t normalized[PROP_NAME_MAX_BYTES + 8];
  size_t len = 0;
  for (size_t i = 0; i < n; i++) {
    uint8_t c = name[i];
    if (c >= 0x80) {
      return NK_ERR_INVALID_CHAR_PROP_NAME;
    }
    // ASCII case, `_`, `-` and white space are ignored, and an initial prefix
    // "is" is not (as Ruby's names of the properties, with the white space of
    // the loose matching of UAX #44 for the names and the values of the
    // properties, UAX44-LM3). UAX #44 defines white space as the property
    // White_Space; its characters in ASCII are U+0009..U+000D and U+0020 (the
    // others are out of ASCII, where no name is).
    // rakelib/generators/unicode_tables.rb checks them.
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
