// The operations on a whole byte sequence of a scheme: scanning, counting
// the characters and finding the offset of one, and the span of an invalid
// part.

#include "common.h"

#include <string.h>  // for memcpy

// ============================================================================
//
// Operations on a whole byte sequence
//
// ============================================================================

// Returns the length of the ASCII prefix of `p[0..n)`, reading a word at a
// time (like Ruby's `search_nonascii`).
static inline size_t ascii_prefix(const uint8_t* p, size_t n) {
  size_t i = 0;
  while (n - i >= 8) {
    uint64_t w;
    memcpy(&w, p + i, 8);
    if ((w & UINT64_C(0x8080808080808080)) != 0) {
      break;
    }
    i += 8;
  }
  while (i < n && p[i] < 0x80) {
    i++;
  }
  return i;
}

// Returns the number of UTF-8 lead bytes (bytes that are not 0b10xxxxxx) in
// `p[0..n)`, reading a word at a time.
static inline size_t utf_8_lead_bytes(const uint8_t* p, size_t n) {
  size_t count = 0;
  size_t i = 0;
  while (n - i >= 8) {
    uint64_t w;
    memcpy(&w, p + i, 8);
    // A byte is a continuation byte iff its bit 7 is 1 and its bit 6 is 0.
    uint64_t cont = (w >> 7) & ~(w >> 6) & UINT64_C(0x0101010101010101);
    count += 8 - (size_t)((cont * UINT64_C(0x0101010101010101)) >> 56);
    i += 8;
  }
  for (; i < n; i++) {
    if ((p[i] & 0xC0) != 0x80) {
      count++;
    }
  }
  return count;
}

nk_scan_t nk_scheme_scan(nk_scheme_t s, const uint8_t* p, size_t n) {
  bool ascii_compatible = (ink_scheme_info_table[s].flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  bool seven_bit = true;
  size_t i = 0;
  while (i < n) {
    if (ascii_compatible && p[i] < 0x80) {
      i += ascii_prefix(p + i, n - i);
      continue;
    }

    seven_bit = false;
    nk_char_t r = nk_scheme_next(s, p + i, n - i);
    if (r.status != NK_CHAR_VALID) {
      return (nk_scan_t){.kind = NK_RANGE_BROKEN, .first_invalid = i};
    }
    i += r.len;
  }

  return (nk_scan_t){.kind = seven_bit && ascii_compatible ? NK_RANGE_7BIT : NK_RANGE_VALID, .first_invalid = n};
}

size_t nk_scheme_count(nk_scheme_t s, const uint8_t* p, size_t n) {
  const nk_scheme_info_t* info = &ink_scheme_info_table[s];
  if ((info->flags & NK_SCHEME_FLAG_FIXED_WIDTH) != 0 && info->min_len == 1) {
    return n;
  }

  bool ascii_compatible = (info->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  size_t count = 0;
  size_t i = 0;
  while (i < n) {
    if (ascii_compatible && p[i] < 0x80) {
      size_t k = ascii_prefix(p + i, n - i);
      i += k;
      count += k;
      continue;
    }
    i += nk_scheme_next(s, p + i, n - i).len;
    count++;
  }
  return count;
}

size_t nk_scheme_count_valid(nk_scheme_t s, const uint8_t* p, size_t n) {
  if (s == NK_SCHEME_UTF_8) {
    return utf_8_lead_bytes(p, n);
  }
  return nk_scheme_count(s, p, n);
}

size_t nk_scheme_offset_of(nk_scheme_t s, const uint8_t* p, size_t n, size_t index) {
  const nk_scheme_info_t* info = &ink_scheme_info_table[s];
  if ((info->flags & NK_SCHEME_FLAG_FIXED_WIDTH) != 0 && info->min_len == 1) {
    return index < n ? index : n;
  }

  bool ascii_compatible = (info->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  size_t i = 0;
  while (i < n && index > 0) {
    if (ascii_compatible && p[i] < 0x80) {
      size_t k = ascii_prefix(p + i, (n - i < index ? n - i : index));
      i += k;
      index -= k;
      continue;
    }
    i += nk_scheme_next(s, p + i, n - i).len;
    index--;
  }
  return i;
}

size_t nk_scheme_offset_of_valid(nk_scheme_t s, const uint8_t* p, size_t n, size_t index) {
  if (s != NK_SCHEME_UTF_8) {
    return nk_scheme_offset_of(s, p, n, index);
  }

  // Skip whole words while they surely contain at most `index` lead bytes (a
  // word has at most 8 of them, so it never has more than `index` >= 8).
  size_t i = 0;
  while (n - i >= 8 && index >= 8) {
    size_t lead = utf_8_lead_bytes(p + i, 8);
    i += 8;
    index -= lead;
  }
  // Move to the next head (we may be in the middle of a character).
  while (i < n && (p[i] & 0xC0) == 0x80) {
    i++;
  }
  while (i < n && index > 0) {
    i += (size_t)nk_scheme_utf_8_width[p[i]] > 0 ? (size_t)nk_scheme_utf_8_width[p[i]] : 1;
    index--;
  }
  return i < n ? i : n;
}

size_t nk_scheme_invalid_span(nk_scheme_t s, const uint8_t* p, size_t n) {
  nk_char_t c = nk_scheme_next(s, p, n);
  if (c.status == NK_CHAR_VALID) {
    return 0;
  }

  if (s != NK_SCHEME_UTF_8) {
    // An incomplete character at the end is one maximal invalid part. For an
    // invalid one, the longest prefix that is still a valid prefix of a
    // character, at least the minimal unit.
    if (c.status == NK_CHAR_INCOMPLETE) {
      return n;
    }
    size_t span = c.len;
    size_t max = ink_scheme_info_table[s].max_len < n ? ink_scheme_info_table[s].max_len : n;
    for (size_t k = span + 1; k < max; k++) {
      if (nk_scheme_next(s, p, k).status != NK_CHAR_INCOMPLETE) {
        break;
      }
      span = k;
    }
    return span;
  }

  int8_t state = nk_scheme_utf_8_trans[0][p[0]];
  if (state == UTF_8_TRANS_FAILURE) {
    return 1;
  }

  size_t i = 1;
  while (i < n) {
    state = nk_scheme_utf_8_trans[state][p[i]];
    if (state == UTF_8_TRANS_FAILURE) {
      return i;
    }
    i++;
  }
  return i;
}
