#include <internal/naraku_charset_internal.h>

#include <string.h>  // for memcmp

#include "generated/name2prop.gen.h"

// The name is looked up in the table of tools/gen_prop_names.rb (the names
// of the properties of characters and of strings): it is
// normalized (a name longer than the longest one stops there), hashed by words
// of 8 bytes, the hash chooses a bucket and its displacement a slot, and the
// name of the slot is compared with it.

static inline uint64_t prop_name_mix(uint64_t hash, uint64_t word) {
  hash = (hash ^ word) * UINT64_C(0x9E3779B97F4A7C15);
  return hash ^ (hash >> 32);
}

static inline uint64_t prop_name_fmix64(uint64_t hash) {
  hash ^= hash >> 33;
  hash *= UINT64_C(0xFF51AFD7ED558CCD);
  hash ^= hash >> 33;
  hash *= UINT64_C(0xC4CEB9FE1A85EC53);
  return hash ^ (hash >> 33);
}

static inline uint32_t prop_name_fmix32(uint32_t hash) {
  hash ^= hash >> 16;
  hash *= 0x85EBCA6BU;
  hash ^= hash >> 13;
  hash *= 0xC2B2AE35U;
  return hash ^ (hash >> 16);
}

// A number in 0..count - 1 from a number of 32 bits.
static inline uint32_t prop_name_reduce(uint32_t value, uint32_t count) {
  return (uint32_t)(((uint64_t)value * count) >> 32);
}

// The word of the 8 bytes at `p`, the first byte the lowest.
static inline uint64_t prop_name_word(const uint8_t* p) {
  return (uint64_t)p[0] | ((uint64_t)p[1] << 8) | ((uint64_t)p[2] << 16) | ((uint64_t)p[3] << 24) |
         ((uint64_t)p[4] << 32) | ((uint64_t)p[5] << 40) | ((uint64_t)p[6] << 48) | ((uint64_t)p[7] << 56);
}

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
    // others are out of ASCII, where no name is). tools/gen_prop_names.rb
    // checks them.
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

  uint64_t hash = 0;
  size_t k = 0;
  for (; k + 8 <= len; k += 8) {
    hash = prop_name_mix(hash, prop_name_word(normalized + k));
  }
  hash = prop_name_fmix64(prop_name_mix(hash, prop_name_word(normalized + k) ^ ((uint64_t)len << 56)));

  uint16_t displacement = PROP_NAME_DISPLACEMENTS[prop_name_reduce((uint32_t)(hash >> 32), PROP_NAME_BUCKET_COUNT)];
  uint32_t slot = prop_name_reduce(
    prop_name_fmix32((uint32_t)hash ^ (uint32_t)(displacement * UINT32_C(0x9E3779B9))),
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

bool ink_ranges_contain(const uint32_t* intervals, size_t len, uint32_t code) {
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
