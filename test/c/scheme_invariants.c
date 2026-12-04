/**
 * Invariants of the schemes (`include/naraku/scheme.h`), for every scheme.
 *
 * - The constant information agrees with reading single bytes.
 * - Every valid code (found by walking the byte sequences that the scheme reads
 *   as valid characters) encodes to its bytes and back, and no other code
 *   encodes.
 * - On all the sequences of 1 and 2 bytes and on random sequences: `next`,
 *   `count`, `offset_of` and `scan` agree, the variants for valid bytes,
 *   `length` and the inline ones (`next_inline`, `length_inline`) agree with
 *   them,
 *   `invalid_span` at each step is 0 exactly at a valid character (and the
 *   rest of the bytes at an incomplete one), and `char_head` is the
 *   head of the containing sequence (by the definition of each scheme) and
 *   agrees with `char_head_cached` and `char_head_inline`.
 */

#include "test_support.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// ============================================================================
//
// Inputs
//
// ============================================================================

// The bytes of every role in the schemes whose roles are written by hand
// (first, second, both, ASCII that can be a second byte, digits of GB18030,
// SS2, leading codes, invalid bytes). The other schemes take random valid
// characters, prefixes of them and random bytes only.
static const uint8_t* alphabet_of(nk_scheme_t s, size_t* out_len) {
  static const uint8_t utf_8[] =
    {0x41, 0x7F, 0x80, 0x9F, 0xA0, 0xBF, 0xC2, 0xDF, 0xE0, 0xE3, 0xED, 0xEF, 0xF0, 0xF4, 0xF5, 0xFF};
  static const uint8_t shift_jis[] = {0x41, 0x5C, 0x7F, 0x80, 0x81, 0x9F, 0xA0, 0xA1, 0xDF, 0xE0, 0xFC, 0xFD};
  static const uint8_t euc_kr[] = {0x41, 0x7F, 0x80, 0xA0, 0xA1, 0xB0, 0xFE, 0xFF};
  static const uint8_t big5[] = {0x40, 0x41, 0x7E, 0x7F, 0x80, 0x87, 0xA0, 0xA1, 0xA4, 0xFE, 0xFF};
  static const uint8_t big5_hkscs[] = {0x40, 0x41, 0x7F, 0x80, 0x86, 0x87, 0xA0, 0xA1, 0xFE, 0xFF};
  static const uint8_t big5_uao[] = {0x40, 0x41, 0x7F, 0x80, 0x81, 0xA0, 0xA1, 0xFE, 0xFF};
  static const uint8_t gbk[] = {0x30, 0x40, 0x41, 0x7F, 0x80, 0x81, 0xA1, 0xFE, 0xFF};
  static const uint8_t cp949[] = {0x40, 0x41, 0x5B, 0x61, 0x7F, 0x80, 0x81, 0xA1, 0xFE, 0xFF};
  static const uint8_t gb18030[] = {0x30, 0x39, 0x40, 0x41, 0x7F, 0x80, 0x81, 0xA1, 0xFE, 0xFF};
  static const uint8_t euc_tw[] = {0x41, 0x80, 0x8E, 0xA1, 0xA2, 0xB0, 0xB1, 0xFE, 0xFF};
  static const uint8_t emacs_mule[] = {0x41, 0x80, 0x81, 0x90, 0x9A, 0x9C, 0x9D, 0x9E, 0xA0, 0xE0, 0xF0, 0xF5, 0xFF};
  static const uint8_t euc_jp[] = {0x41, 0x7F, 0x80, 0x8E, 0x8F, 0xA0, 0xA1, 0xB0, 0xDF, 0xE0, 0xFE, 0xFF};
  static const uint8_t utf_16_32[] = {0x00, 0x10, 0x11, 0x41, 0xD8, 0xDB, 0xDC, 0xDF, 0xE0, 0xFF};
  static const uint8_t generic[] = {0x00, 0x41, 0x7F, 0x80, 0xFF};
#define ALPHABET(a) (*out_len = sizeof(a), a)
  switch (s) {
    case NK_SCHEME_UTF_8:
    case NK_SCHEME_WTF_8:
    case NK_SCHEME_CESU_8:
      return ALPHABET(utf_8);
    case NK_SCHEME_SHIFT_JIS:
      return ALPHABET(shift_jis);
    case NK_SCHEME_EUC_JP:
      return ALPHABET(euc_jp);
    case NK_SCHEME_EUC_KR:
      return ALPHABET(euc_kr);
    case NK_SCHEME_BIG5:
      return ALPHABET(big5);
    case NK_SCHEME_BIG5_HKSCS:
      return ALPHABET(big5_hkscs);
    case NK_SCHEME_BIG5_UAO:
      return ALPHABET(big5_uao);
    case NK_SCHEME_GBK:
      return ALPHABET(gbk);
    case NK_SCHEME_CP949:
      return ALPHABET(cp949);
    case NK_SCHEME_GB18030:
      return ALPHABET(gb18030);
    case NK_SCHEME_EUC_TW:
      return ALPHABET(euc_tw);
    case NK_SCHEME_EMACS_MULE:
      return ALPHABET(emacs_mule);
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return ALPHABET(utf_16_32);
    case NK_SCHEME_SINGLE_BYTE:
    case NK_SCHEME_US_ASCII:
      return ALPHABET(generic);
  }
#undef ALPHABET
  *out_len = sizeof(generic);
  return generic;
}

// A random sequence: bytes of the alphabet, valid characters, prefixes of
// valid characters, random bytes, and (in long ones) runs of ASCII.
static size_t random_sequence(nk_scheme_t s, test_rng_t* rng, uint8_t* out, size_t cap) {
  size_t alphabet_len;
  const uint8_t* alphabet = alphabet_of(s, &alphabet_len);
  const test_codes_t* valid = test_valid_codes(s);
  bool long_one = test_rng_below(rng, 10) == 0;
  size_t target = long_one ? test_rng_range(rng, 8, 80) : test_rng_range(rng, 1, 16);
  if (target > cap) {
    target = cap;
  }
  size_t n = 0;
  while (n < target) {
    uint8_t char_bytes[NK_SCHEME_MAX_CHAR_LEN];
    uint32_t kind = test_rng_below(rng, 10);
    if (long_one && kind < 6) {
      out[n++] = (uint8_t)test_rng_range(rng, 0x20, 0x7E);
    } else if (kind < 5) {
      out[n++] = alphabet[test_rng_below(rng, (uint32_t)alphabet_len)];
    } else if (kind < 8) {
      uint32_t code = valid->codes[test_rng_below(rng, (uint32_t)valid->count)];
      size_t len = test_encode(s, code, char_bytes, sizeof(char_bytes));
      size_t take = kind == 7 && len > 1 ? test_rng_range(rng, 1, (uint32_t)len - 1) : len;
      for (size_t i = 0; i < take && n < target; i++) {
        out[n++] = char_bytes[i];
      }
    } else {
      out[n++] = (uint8_t)test_rng_below(rng, 256);
    }
  }
  return n;
}

// ============================================================================
//
// The head of the containing sequence, by definition
//
// ============================================================================

static bool sjis_first(uint8_t x) {
  return (x >= 0x81 && x <= 0x9F) || (x >= 0xE0 && x <= 0xFC);
}

static bool sjis_second(uint8_t x) {
  return (x >= 0x40 && x <= 0x7E) || (x >= 0x80 && x <= 0xFC);
}

// UTF-8 (and the schemes of its form): go back over at most 3 continuation
// bytes; a first byte there whose declared length covers `pos` is the head,
// otherwise `pos` itself.
static size_t utf_8_containing_head(const uint8_t* b, size_t n, size_t pos) {
  if (pos == n) {
    return n;
  }
  size_t k = 0;
  while (k < 3 && k < pos && (b[pos - k] & 0xC0) == 0x80) {
    k++;
  }
  size_t q = pos - k;
  if (q == pos || (b[q] & 0xC0) == 0x80) {
    return pos;
  }
  size_t declared = 1;
  if (b[q] >= 0xC2 && b[q] <= 0xDF) {
    declared = 2;
  } else if (b[q] >= 0xE0 && b[q] <= 0xEF) {
    declared = 3;
  } else if (b[q] >= 0xF0 && b[q] <= 0xF4) {
    declared = 4;
  }
  return q + declared > pos ? q : pos;
}

// Shift_JIS: the start of the sequence covering `pos`, where a first byte
// followed by a byte that can be a second byte declares 2 bytes, from the
// start of the run of bytes that can be first bytes.
static size_t sjis_containing_head(const uint8_t* b, size_t n, size_t pos) {
  if (pos == n || !sjis_second(b[pos])) {
    return pos;
  }
  size_t k = pos;
  while (k > 0 && sjis_first(b[k - 1])) {
    k--;
  }
  size_t i = k;
  while (i < pos) {
    size_t declared = sjis_first(b[i]) && (i + 1 >= n || sjis_second(b[i + 1])) ? 2 : 1;
    if (i + declared > pos) {
      return i;
    }
    i += declared;
  }
  return pos;
}

// The schemes of East Asia but Shift_JIS, and the single-byte schemes: the step
// covering `pos` of the walk from the start, where a step is a valid character
// or the maximal invalid subpart.
static void walk_heads(nk_scheme_t s, const uint8_t* b, size_t n, size_t* heads) {
  size_t offset = 0;
  while (offset < n) {
    nk_char_t r = nk_scheme_next(s, b + offset, n - offset);
    size_t len = r.status == NK_CHAR_VALID ? r.len : nk_scheme_invalid_span(s, b + offset, n - offset);
    if (len == 0 || offset + len > n) {
      len = 1;  // reported by the checks of invalid_span
    }
    for (size_t i = 0; i < len; i++) {
      heads[offset + i] = offset;
    }
    offset += len;
  }
  heads[n] = n;
}

// CESU-8: as UTF-8 without the four-byte sequences, and the second half (the
// 3 bytes of a low surrogate: ED B0..BF and a continuation byte) of a
// supplementary character goes back to the first half (a high surrogate)
// before it.
static size_t cesu_8_containing_head(const uint8_t* b, size_t n, size_t pos) {
  size_t q = utf_8_containing_head(b, n, pos);
  if (q == n || b[q] >= 0xF0) {
    return pos;
  }
  if (
    q >= 3 && q + 2 < n && b[q] == 0xED && b[q + 1] >= 0xB0 && b[q + 1] <= 0xBF && (b[q + 2] & 0xC0) == 0x80 &&
    b[q - 3] == 0xED && b[q - 2] >= 0xA0 && b[q - 2] <= 0xAF && (b[q - 1] & 0xC0) == 0x80
  ) {
    return q - 3;
  }
  return q;
}

// UTF-16 and WTF-16: by code units from the start (the bytes of a trailing
// partial unit are a unit), and a whole low surrogate goes back to a high
// surrogate before it.
static size_t utf_16_containing_head(nk_scheme_t s, const uint8_t* b, size_t n, size_t pos) {
  if (pos == n) {
    return n;
  }
  bool big = s == NK_SCHEME_UTF_16BE || s == NK_SCHEME_WTF_16BE;
  size_t unit = pos - pos % 2;
  if (unit >= 2 && unit + 2 <= n) {
    unsigned this_high = big ? b[unit] : b[unit + 1];
    unsigned prev_high = big ? b[unit - 2] : b[unit - 1];
    if (this_high >= 0xDC && this_high <= 0xDF && prev_high >= 0xD8 && prev_high <= 0xDB) {
      return unit - 2;
    }
  }
  return unit;
}

typedef enum {
  HEAD_DEFINITION_UTF_8,
  HEAD_DEFINITION_CESU_8,
  HEAD_DEFINITION_SHIFT_JIS,
  HEAD_DEFINITION_UTF_16,
  HEAD_DEFINITION_UTF_32,
  HEAD_DEFINITION_WALK,
} head_definition_t;

static head_definition_t head_definition_of(nk_scheme_t s) {
  switch (s) {
    case NK_SCHEME_UTF_8:
    case NK_SCHEME_WTF_8:
      return HEAD_DEFINITION_UTF_8;
    case NK_SCHEME_CESU_8:
      return HEAD_DEFINITION_CESU_8;
    case NK_SCHEME_SHIFT_JIS:
      return HEAD_DEFINITION_SHIFT_JIS;
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
      return HEAD_DEFINITION_UTF_16;
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return HEAD_DEFINITION_UTF_32;
    default:
      return HEAD_DEFINITION_WALK;
  }
}

// ============================================================================
//
// The checks of one sequence
//
// ============================================================================

typedef struct {
  size_t offset;
  nk_char_t r;
} forward_char_t;

typedef struct {
  forward_char_t* chars;
  size_t* heads;
  size_t* expected_heads;
  uint64_t* cache_bits;
} sequence_scratch_t;

#define MAX_SEQUENCE 96

static void check_sequence(nk_scheme_t s, const uint8_t* b, size_t n, sequence_scratch_t* scratch) {
  const nk_scheme_info_t* info = nk_scheme_info(s);
  const char* name = test_scheme_name(s);
  const char* hex = test_hex(b, n);

  // The minimal-unit advance with `next`.
  size_t count = 0;
  size_t first_invalid = n;
  bool all_ascii = true;
  for (size_t offset = 0; offset < n;) {
    nk_char_t r = nk_scheme_next(s, b + offset, n - offset);
    if (!CHECK(r.len >= 1 && r.len <= n - offset, "%s: %s at %zu: len %u", name, hex, offset, r.len)) {
      return;
    }
    scratch->chars[count++] = (forward_char_t){offset, r};
    if (r.status == NK_CHAR_VALID) {
      CHECK(r.missing == 0, "%s: %s at %zu", name, hex, offset);
      // `encode` and `next` are inverse.
      uint8_t buf[NK_SCHEME_MAX_CHAR_LEN];
      size_t len = test_encode(s, r.code, buf, sizeof(buf));
      CHECK(
        len == r.len && memcmp(buf, b + offset, len) == 0,
        "%s: %s at %zu: code %X encodes to %s",
        name,
        hex,
        offset,
        r.code,
        test_hex(buf, len)
      );
      size_t valid_len = 0;
      uint32_t code = nk_scheme_next_valid(s, b + offset, n - offset, &valid_len);
      CHECK(code == r.code && valid_len == r.len, "%s: %s at %zu: next_valid", name, hex, offset);
    } else {
      CHECK(r.code == 0, "%s: %s at %zu: code of a non-valid character", name, hex, offset);
      if (first_invalid == n) {
        first_invalid = offset;
      }
      if (r.status == NK_CHAR_INCOMPLETE) {
        CHECK(
          r.missing >= 1 && n - offset + r.missing <= info->max_len,
          "%s: %s at %zu: missing %u",
          name,
          hex,
          offset,
          r.missing
        );
      } else {
        CHECK(r.status == NK_CHAR_INVALID && r.missing == 0, "%s: %s at %zu: status", name, hex, offset);
      }
    }
    // `invalid_span` is 0 exactly at a valid character, the rest of the bytes
    // at an incomplete one, and at most the longest character at an invalid one.
    size_t span_here = nk_scheme_invalid_span(s, b + offset, n - offset);
    if (r.status == NK_CHAR_VALID) {
      CHECK_EQ(span_here, 0, "%s: %s at %zu: invalid_span", name, hex, offset);
    } else if (r.status == NK_CHAR_INCOMPLETE) {
      CHECK_EQ(span_here, n - offset, "%s: %s at %zu: invalid_span of an incomplete character", name, hex, offset);
    } else {
      CHECK(
        span_here >= 1 && span_here <= n - offset && span_here <= info->max_len,
        "%s: %s at %zu: invalid_span %zu",
        name,
        hex,
        offset,
        span_here
      );
    }
    // The length and the inline length agree: the length of a valid
    // character, 0 for an invalid unit, and minus the missing bytes for an
    // incomplete one.
    int expected_length = r.status == NK_CHAR_VALID ? (int)r.len : r.status == NK_CHAR_INVALID ? 0 : -(int)r.missing;
    CHECK(
      nk_scheme_length(s, b + offset, n - offset) == expected_length,
      "%s: %s at %zu: nk_scheme_length is %d, not %d",
      name,
      hex,
      offset,
      nk_scheme_length(s, b + offset, n - offset),
      expected_length
    );
    CHECK(
      nk_scheme_length_inline(s, b + offset, n - offset) == expected_length,
      "%s: %s at %zu: nk_scheme_length_inline is %d, not %d",
      name,
      hex,
      offset,
      nk_scheme_length_inline(s, b + offset, n - offset),
      expected_length
    );
    // The inline variant agrees.
    nk_char_t inline_r = nk_scheme_next_inline(s, b + offset, n - offset);
    CHECK(
      inline_r.status == r.status && inline_r.len == r.len && inline_r.code == r.code && inline_r.missing == r.missing,
      "%s: %s at %zu: nk_scheme_next_inline",
      name,
      hex,
      offset
    );
    offset += r.len;
  }
  for (size_t i = 0; i < n; i++) {
    all_ascii = all_ascii && b[i] < 0x80;
  }
  bool valid = first_invalid == n;

  // `count`, `offset_of` and `scan`.
  CHECK_EQ(nk_scheme_count(s, b, n), count, "%s: %s: count", name, hex);
  for (size_t i = 0; i < count; i++) {
    CHECK_EQ(nk_scheme_offset_of(s, b, n, i), scratch->chars[i].offset, "%s: %s: offset_of %zu", name, hex, i);
  }
  CHECK_EQ(nk_scheme_offset_of(s, b, n, count), n, "%s: %s: offset_of the end", name, hex);
  CHECK_EQ(nk_scheme_offset_of(s, b, n, count + 1), n, "%s: %s: offset_of beyond the end", name, hex);
  nk_scan_t scan = nk_scheme_scan(s, b, n);
  CHECK_EQ(scan.first_invalid, first_invalid, "%s: %s: scan", name, hex);
  nk_range_kind_t expected_kind = !valid                                                         ? NK_RANGE_BROKEN
                                  : all_ascii && (info->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) ? NK_RANGE_7BIT
                                                                                                 : NK_RANGE_VALID;
  CHECK_EQ(scan.kind, expected_kind, "%s: %s: scan kind", name, hex);

  // The variants for valid bytes agree on valid bytes.
  if (valid) {
    CHECK_EQ(nk_scheme_count_valid(s, b, n), count, "%s: %s: count_valid", name, hex);
    for (size_t i = 0; i <= count + 1; i++) {
      CHECK_EQ(
        nk_scheme_offset_of_valid(s, b, n, i),
        nk_scheme_offset_of(s, b, n, i),
        "%s: %s: offset_of_valid %zu",
        name,
        hex,
        i
      );
    }
  }

  // `char_head`: on valid bytes, the boundaries of the forward scan; on all
  // bytes, the head of the containing sequence by the definition of the scheme.
  size_t* expected = scratch->expected_heads;
  if (valid) {
    for (size_t i = 0; i < count; i++) {
      for (size_t k = 0; k < scratch->chars[i].r.len; k++) {
        expected[scratch->chars[i].offset + k] = scratch->chars[i].offset;
      }
    }
    expected[n] = n;
  } else {
    switch (head_definition_of(s)) {
      case HEAD_DEFINITION_UTF_8:
        for (size_t pos = 0; pos <= n; pos++) {
          expected[pos] = utf_8_containing_head(b, n, pos);
        }
        break;
      case HEAD_DEFINITION_CESU_8:
        for (size_t pos = 0; pos <= n; pos++) {
          expected[pos] = cesu_8_containing_head(b, n, pos);
        }
        break;
      case HEAD_DEFINITION_SHIFT_JIS:
        for (size_t pos = 0; pos <= n; pos++) {
          expected[pos] = sjis_containing_head(b, n, pos);
        }
        break;
      case HEAD_DEFINITION_UTF_16:
        for (size_t pos = 0; pos <= n; pos++) {
          expected[pos] = utf_16_containing_head(s, b, n, pos);
        }
        break;
      case HEAD_DEFINITION_UTF_32:
        for (size_t pos = 0; pos <= n; pos++) {
          expected[pos] = pos == n ? n : pos - pos % 4;
        }
        break;
      case HEAD_DEFINITION_WALK:
        walk_heads(s, b, n, expected);
        break;
    }
  }
  size_t* heads = scratch->heads;
  for (size_t pos = 0; pos <= n; pos++) {
    heads[pos] = nk_scheme_char_head(s, b, n, pos);
    CHECK_EQ(heads[pos], expected[pos], "%s: %s: char_head at %zu", name, hex, pos);
    CHECK_EQ(nk_scheme_char_head_inline(s, b, n, pos), heads[pos], "%s: %s: char_head_inline at %zu", name, hex, pos);
  }

  // `char_head_cached` agrees with `char_head`: with enough storage and with
  // none, from the end to the start and in a random order.
  size_t words = (n + 1) / 64 + 1;
  for (int variant = 0; variant < 3; variant++) {
    nk_head_cache_t cache;
    memset(scratch->cache_bits, 0, words * sizeof(uint64_t));
    nk_head_cache_init(&cache, scratch->cache_bits, variant == 1 ? 0 : words);
    if (variant < 2) {
      for (size_t i = 0; i <= n; i++) {
        size_t pos = n - i;
        CHECK_EQ(
          nk_scheme_char_head_cached(s, b, n, pos, &cache),
          heads[pos],
          "%s: %s: char_head_cached at %zu (%s storage)",
          name,
          hex,
          pos,
          variant == 0 ? "enough" : "no"
        );
      }
    } else {
      test_rng_t rng = test_rng_new(n * 31 + b[0]);
      for (size_t i = 0; i <= n; i++) {
        size_t pos = test_rng_below(&rng, (uint32_t)n + 1);
        CHECK_EQ(
          nk_scheme_char_head_cached(s, b, n, pos, &cache),
          heads[pos],
          "%s: %s: char_head_cached at %zu (random order)",
          name,
          hex,
          pos
        );
      }
    }
  }
}

void test_check_scheme_sequence(nk_scheme_t s, const uint8_t* b, size_t n) {
  if (n == 0) {
    return;
  }
  sequence_scratch_t scratch = {
    test_xcalloc(n + 1, sizeof(forward_char_t)),
    test_xcalloc(n + 1, sizeof(size_t)),
    test_xcalloc(n + 1, sizeof(size_t)),
    test_xcalloc((n + 1) / 64 + 1, sizeof(uint64_t)),
  };
  check_sequence(s, b, n, &scratch);
  free(scratch.chars);
  free(scratch.heads);
  free(scratch.expected_heads);
  free(scratch.cache_bits);
}

// ============================================================================
//
// Test cases
//
// ============================================================================

static void test_scheme_info(const void* arg) {
  (void)arg;
  for (int si = 0; si < NK_SCHEME_COUNT; si++) {
    nk_scheme_t s = (nk_scheme_t)si;
    const char* name = test_scheme_name(s);
    const nk_scheme_info_t* info = nk_scheme_info(s);
    CHECK((info->flags & NK_SCHEME_FLAG_UNIMPLEMENTED) == 0, "%s is not implemented", name);
    CHECK(
      info->min_len >= 1 && info->min_len <= info->max_len && info->max_len <= NK_SCHEME_MAX_CHAR_LEN,
      "%s: min_len %u, max_len %u",
      name,
      info->min_len,
      info->max_len
    );
    if (info->flags & NK_SCHEME_FLAG_FIXED_WIDTH) {
      CHECK(info->min_len == info->max_len, "%s: fixed width", name);
    }
    for (unsigned b = 0; b < 256; b++) {
      uint8_t byte = (uint8_t)b;
      nk_char_t r = nk_scheme_next(s, &byte, 1);
      bool single = r.status == NK_CHAR_VALID && r.len == 1;
      // The set of the single-byte characters is exactly the bytes that are a
      // valid character by themselves.
      CHECK(
        nk_scheme_info_is_single_byte_char(info, byte) == single,
        "%s: single_byte_chars of %02X",
        name,
        (unsigned)byte
      );
      if (b < info->single_byte_below) {
        CHECK(single, "%s: %02X is below single_byte_below", name, (unsigned)byte);
      }
      if ((info->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) && b < 0x80) {
        CHECK(single && r.code == b, "%s: %02X is ASCII", name, (unsigned)byte);
      }
    }
  }
}

static void test_scheme_valid_codes(const void* arg) {
  nk_scheme_t s = *(const nk_scheme_t*)arg;
  const char* name = test_scheme_name(s);
  const nk_scheme_info_t* info = nk_scheme_info(s);
  const test_codes_t* valid = test_valid_codes(s);
  CHECK(valid->count > 0, "%s has no valid code", name);

  bool non_first[256] = {false};
  for (size_t i = 0; i < valid->count; i++) {
    uint32_t code = valid->codes[i];
    CHECK(i == 0 || valid->codes[i - 1] < code, "%s: %X is found twice", name, code);
    uint8_t buf[NK_SCHEME_MAX_CHAR_LEN + 1];
    memset(buf, 0xA5, sizeof(buf));
    nk_encode_t e = nk_scheme_encode(s, code, buf, NK_SCHEME_MAX_CHAR_LEN);
    if (!CHECK(e.status == NK_ENCODE_OK, "%s: %X does not encode (%u)", name, code, e.status)) {
      continue;
    }
    CHECK(e.len >= info->min_len && e.len <= info->max_len, "%s: %X: length %u", name, code, e.len);
    CHECK(buf[e.len] == 0xA5, "%s: %X: written beyond the length", name, code);
    nk_char_t r = nk_scheme_next(s, buf, e.len);
    CHECK(
      r.status == NK_CHAR_VALID && r.len == e.len && r.code == code,
      "%s: %X: %s reads as %X (status %u, len %u)",
      name,
      code,
      test_hex(buf, e.len),
      r.code,
      r.status,
      r.len
    );
    // Without the buffer: the length only.
    nk_encode_t size_only = nk_scheme_encode(s, code, NULL, 0);
    CHECK(size_only.status == NK_ENCODE_OK && size_only.len == e.len, "%s: %X: encode without a buffer", name, code);
    // Nothing is written when the capacity is too small.
    uint8_t small[NK_SCHEME_MAX_CHAR_LEN];
    memset(small, 0x5A, sizeof(small));
    nk_encode_t no_room = nk_scheme_encode(s, code, small, (size_t)e.len - 1);
    CHECK(no_room.status == NK_ENCODE_NO_ROOM && no_room.len == 0, "%s: %X: no room", name, code);
    for (size_t k = 0; k < sizeof(small); k++) {
      CHECK(small[k] == 0x5A, "%s: %X: written with no room", name, code);
    }
    for (size_t k = 1; k < e.len; k++) {
      non_first[buf[k]] = true;
    }
  }

  // A byte can be a non-first byte iff it is one in some valid character.
  for (unsigned b = 0; b < 256; b++) {
    CHECK(nk_scheme_can_be_non_first_byte(s, (uint8_t)b) == non_first[b], "%s: can_be_non_first_byte(%02X)", name, b);
  }

  // No other code encodes: every code below 2^24 (with a sample run, every
  // code below 2^16 and every 17th above), and random larger ones.
  bool unicode = (info->flags & NK_SCHEME_FLAG_UNICODE_CODES) != 0;
  uint32_t limit = unicode ? 0x120000 : 0x1000000;
  uint32_t step_above_bmp = test_depth() == TEST_DEPTH_SAMPLE ? 17 : 1;
  for (uint32_t code = 0; code < limit; code += code < 0x10000 ? 1 : step_above_bmp) {
    nk_encode_t e = nk_scheme_encode(s, code, NULL, 0);
    bool expected = test_codes_contain(valid, code);
    if (!CHECK((e.status == NK_ENCODE_OK) == expected, "%s: %X encodes: %u", name, code, e.status)) {
      continue;
    }
    if (!expected) {
      CHECK(e.len == 0, "%s: %X: the length of a failure", name, code);
    }
  }
  test_rng_t rng = test_rng_new(0x6e61 + (uint64_t)s);
  size_t samples = test_by_depth(100000, 1000000, 20000000);
  for (size_t i = 0; i < samples; i++) {
    uint32_t code = (uint32_t)test_rng_next(&rng);
    if (i % 2 == 1 && valid->count > 0) {
      // Near a valid code: the same bytes but one.
      uint32_t base = valid->codes[test_rng_below(&rng, (uint32_t)valid->count)];
      unsigned shift = 8 * test_rng_below(&rng, 4);
      code = (base & ~(0xFFu << shift)) | (test_rng_below(&rng, 256) << shift);
    }
    nk_encode_t e = nk_scheme_encode(s, code, NULL, 0);
    CHECK((e.status == NK_ENCODE_OK) == test_codes_contain(valid, code), "%s: %X encodes: %u", name, code, e.status);
  }
}

static void test_sequences(const void* arg) {
  nk_scheme_t s = *(const nk_scheme_t*)arg;
  sequence_scratch_t scratch = {
    test_xcalloc(MAX_SEQUENCE + 1, sizeof(forward_char_t)),
    test_xcalloc(MAX_SEQUENCE + 1, sizeof(size_t)),
    test_xcalloc(MAX_SEQUENCE + 1, sizeof(size_t)),
    test_xcalloc(MAX_SEQUENCE / 64 + 2, sizeof(uint64_t)),
  };

  // All the sequences of 1 and 2 bytes. Each is in its own allocation of its
  // exact size, so that a read beyond the end is caught by the checkers.
  for (unsigned b0 = 0; b0 < 256; b0++) {
    uint8_t* one = test_xmalloc(1);
    one[0] = (uint8_t)b0;
    check_sequence(s, one, 1, &scratch);
    free(one);
    for (unsigned b1 = 0; b1 < 256; b1++) {
      uint8_t* two = test_xmalloc(2);
      two[0] = (uint8_t)b0;
      two[1] = (uint8_t)b1;
      check_sequence(s, two, 2, &scratch);
      free(two);
    }
  }

  // Random sequences.
  test_rng_t rng = test_rng_new(0x6e61 * 0x100 + (uint64_t)s);
  size_t samples = test_by_depth(5000, 20000, 200000);
  uint8_t bytes[MAX_SEQUENCE];
  for (size_t i = 0; i < samples; i++) {
    size_t n = random_sequence(s, &rng, bytes, sizeof(bytes));
    uint8_t* exact = test_xmalloc(n);
    memcpy(exact, bytes, n);
    check_sequence(s, exact, n, &scratch);
    free(exact);
  }

  free(scratch.chars);
  free(scratch.heads);
  free(scratch.expected_heads);
  free(scratch.cache_bits);
}

// The cache makes going back over a long run linear: "＝" (0x81 0x81) many
// times in Shift_JIS, where every byte can be a first byte. Without the cache,
// it would take quadratic time (some minutes); with it, well under the limit,
// which a slow build (a checker of memory safety) multiplies by
// NARAKU_TEST_TIME_FACTOR.
#ifndef NARAKU_TEST_TIME_FACTOR
#define NARAKU_TEST_TIME_FACTOR 1
#endif

static void test_head_cache_long_run(const void* arg) {
  (void)arg;
  clock_t started = clock();
  size_t count = 100000;
  size_t n = count * 2;
  uint8_t* bytes = test_xmalloc(n);
  memset(bytes, 0x81, n);
  size_t words = n / 64 + 1;
  uint64_t* bits = test_xcalloc(words, sizeof(uint64_t));
  nk_head_cache_t cache;
  nk_head_cache_init(&cache, bits, words);
  for (size_t i = count; i-- > 0;) {
    CHECK_EQ(nk_scheme_char_head_cached(NK_SCHEME_SHIFT_JIS, bytes, n, i * 2 + 1, &cache), i * 2, "at %zu", i * 2 + 1);
    CHECK_EQ(nk_scheme_char_head_cached(NK_SCHEME_SHIFT_JIS, bytes, n, i * 2, &cache), i * 2, "at %zu", i * 2);
  }
  CHECK_EQ(cache.filled_to, n, "filled_to");
  double elapsed = (double)(clock() - started) / CLOCKS_PER_SEC;
  CHECK(elapsed < 2.0 * NARAKU_TEST_TIME_FACTOR, "%.3f seconds", elapsed);
  free(bits);
  free(bytes);
}

static const nk_scheme_t ALL_SCHEMES[NK_SCHEME_COUNT] = {
  NK_SCHEME_SINGLE_BYTE, NK_SCHEME_US_ASCII,   NK_SCHEME_UTF_8,    NK_SCHEME_WTF_8,    NK_SCHEME_CESU_8,
  NK_SCHEME_UTF_16LE,    NK_SCHEME_UTF_16BE,   NK_SCHEME_WTF_16LE, NK_SCHEME_WTF_16BE, NK_SCHEME_UTF_32LE,
  NK_SCHEME_UTF_32BE,    NK_SCHEME_SHIFT_JIS,  NK_SCHEME_EUC_JP,   NK_SCHEME_EUC_KR,   NK_SCHEME_EUC_TW,
  NK_SCHEME_BIG5,        NK_SCHEME_BIG5_HKSCS, NK_SCHEME_BIG5_UAO, NK_SCHEME_GBK,      NK_SCHEME_CP949,
  NK_SCHEME_GB18030,     NK_SCHEME_EMACS_MULE,
};

void scheme_invariants_register(test_add_fn_t add) {
  char name[96];
  add("scheme/info", test_scheme_info, NULL);
  for (int i = 0; i < NK_SCHEME_COUNT; i++) {
    snprintf(name, sizeof(name), "scheme/valid_codes/%s", test_scheme_name(ALL_SCHEMES[i]));
    add(name, test_scheme_valid_codes, &ALL_SCHEMES[i]);
  }
  for (int i = 0; i < NK_SCHEME_COUNT; i++) {
    snprintf(name, sizeof(name), "scheme/sequences/%s", test_scheme_name(ALL_SCHEMES[i]));
    add(name, test_sequences, &ALL_SCHEMES[i]);
  }
  add("scheme/head_cache_long_run", test_head_cache_long_run, NULL);
}
