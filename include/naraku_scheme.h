/**
 * @file naraku_scheme.h
 *
 * The scheme API: conversion between byte sequences and codes (naming-scheme-charset-encoding, scheme-builtin-enum).
 *
 * A scheme decides how to read bytes: the width of a character, its validity,
 * forward and backward scanning, and encoding. It knows nothing about
 * character properties (they belong to charsets, see `naraku_encoding.h`).
 *
 * A "code" is the value Ruby exposes as `String#ord`: a Unicode code point for
 * Unicode schemes, and the bytes of the character packed into an integer (big
 * endian) for the other schemes (e.g. `0x82A0` for "あ" in Shift_JIS).
 *
 * Everything in this header is C99, has no dependencies, never allocates
 * memory, and has no mutable global state.
 */

#ifndef NARAKU_SCHEME_H
#define NARAKU_SCHEME_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <naraku_common.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Schemes.
 *
 * The values are part of the ABI: new schemes are only appended, and the
 * existing values never change (scheme-builtin-enum).
 *
 * In M1, only `NK_SCHEME_SINGLE_BYTE`, `NK_SCHEME_US_ASCII`, `NK_SCHEME_UTF_8`
 * and `NK_SCHEME_SHIFT_JIS` are implemented. `nk_scheme_info` answers for all
 * schemes, and reports the unimplemented ones with
 * `NK_SCHEME_FLAG_UNIMPLEMENTED`. The other functions accept an unimplemented
 * scheme without undefined behavior: every byte is an invalid character of
 * length 1, and encoding always fails with `NK_ENCODE_INVALID_CODE`.
 */
typedef enum {
  NK_SCHEME_SINGLE_BYTE = 0,  // all 256 bytes are valid characters
  NK_SCHEME_US_ASCII = 1,     // bytes >= 0x80 are invalid
  NK_SCHEME_UTF_8 = 2,
  NK_SCHEME_WTF_8 = 3,
  NK_SCHEME_CESU_8 = 4,
  NK_SCHEME_UTF_16LE = 5,
  NK_SCHEME_UTF_16BE = 6,
  NK_SCHEME_WTF_16LE = 7,
  NK_SCHEME_WTF_16BE = 8,
  NK_SCHEME_UTF_32LE = 9,
  NK_SCHEME_UTF_32BE = 10,
  NK_SCHEME_SHIFT_JIS = 11,
  NK_SCHEME_EUC_JP = 12,
  NK_SCHEME_EUC_KR = 13,
  NK_SCHEME_EUC_TW = 14,
  NK_SCHEME_BIG5 = 15,
  NK_SCHEME_BIG5_HKSCS = 16,
  NK_SCHEME_BIG5_UAO = 17,
  NK_SCHEME_GBK = 18,
  NK_SCHEME_CP949 = 19,
  NK_SCHEME_GB18030 = 20,
  NK_SCHEME_EMACS_MULE = 21,
} nk_scheme_t;

/**
 * The number of schemes (the largest value plus one).
 */
#define NK_SCHEME_COUNT 22

/**
 * Flags of a scheme (a set of bits, bitwise OR). They are read from
 * `nk_scheme_info_t` (Naraku sets them; there is no invalid combination to
 * pass).
 */
typedef enum {
  /** Bytes 0x00..0x7F are the ASCII characters. */
  NK_SCHEME_FLAG_ASCII_COMPATIBLE = 1U << 0,
  /** Codes are Unicode code points. */
  NK_SCHEME_FLAG_UNICODE_CODES = 1U << 1,
  /** All characters have the same width. */
  NK_SCHEME_FLAG_FIXED_WIDTH = 1U << 2,
  /** The head of a character is decided by the bytes near the position. */
  NK_SCHEME_FLAG_SELF_SYNC = 1U << 3,
  /** The head of a character needs the parity from the start (e.g. UTF-16). */
  NK_SCHEME_FLAG_BACK_NEEDS_START = 1U << 4,
  /** Finding the head of a character may scan back to the start (e.g. Shift_JIS). */
  NK_SCHEME_FLAG_BACK_LINEAR = 1U << 5,
  /** The scheme is declared but not implemented yet (M1). */
  NK_SCHEME_FLAG_UNIMPLEMENTED = 1U << 15,
} nk_scheme_flag_t;

/**
 * Constant information of a scheme.
 */
typedef struct {
  uint8_t min_len;
  uint8_t max_len;
  /** A first byte below this value is a single-byte character (0x80, 0x100 or 0). */
  uint16_t single_byte_below;
  nk_scheme_flag_t flags;
  /**
   * The set of the bytes that are single-byte characters by themselves, as a
   * bitmap (bit `b % 64` of `single_byte_chars[b / 64]`). It is not always a
   * range below `single_byte_below`: in Shift_JIS, 0xA1..0xDF (the single-byte
   * katakana) are also single-byte characters. Empty for the unimplemented
   * schemes.
   */
  uint64_t single_byte_chars[4];
} nk_scheme_info_t;

/**
 * Returns whether the byte `b` is a single-byte character by itself in the
 * scheme of `info`.
 */
static inline bool nk_scheme_info_is_single_byte_char(const nk_scheme_info_t* info, uint8_t b) {
  return (info->single_byte_chars[b / 64] >> (b % 64) & 1) != 0;
}

/**
 * The maximum length of a character in any scheme (6 for CESU-8).
 */
#define NK_SCHEME_MAX_CHAR_LEN 6

/**
 * Returns the constant information of the scheme `s`.
 *
 * `s` must be a value of `nk_scheme_t`.
 */
NARAKU_EXPORTED_FUNCTION
const nk_scheme_info_t* nk_scheme_info(nk_scheme_t s);

/**
 * Returns whether the byte `b` can be a byte other than the first byte of a
 * character (a continuation byte or a trail byte): 0x80..0xBF in UTF-8, and
 * 0x40..0x7E and 0x80..0xFC in Shift_JIS. A search that goes backward can
 * start at a byte for which this is false without finding the head of its
 * character (Onigmo's `is_allowed_reverse_match`). Always false for the
 * single-byte and the unimplemented schemes.
 */
NARAKU_EXPORTED_FUNCTION
bool nk_scheme_can_be_non_first_byte(nk_scheme_t s, uint8_t b);

// ============================================================================
//
// Reading one character
//
// ============================================================================

typedef enum {
  NK_CHAR_VALID = 0,
  NK_CHAR_INVALID = 1,
  /** The bytes end in the middle of a character that is valid so far. */
  NK_CHAR_INCOMPLETE = 2,
} nk_char_status_t;

/**
 * The result of reading one character.
 */
typedef struct {
  /** The code of the character. `0` unless `status` is `NK_CHAR_VALID`. */
  uint32_t code;
  /**
   * The number of bytes to advance. Always at least 1 and at most the number of
   * the remaining bytes, so `p += r.len` is always safe.
   *
   * For an invalid or incomplete character, this is the minimum unit of the
   * scheme (the minimal-unit advance: 1 byte for ASCII-compatible schemes).
   */
  uint8_t len;
  /** A value of `nk_char_status_t`. */
  uint8_t status;
  /** For `NK_CHAR_INCOMPLETE`, the number of the missing bytes. Otherwise `0`. */
  uint8_t missing;
} nk_char_t;

/**
 * Reads the character at `p`.
 *
 * `n` is the number of the remaining bytes and must be at least 1.
 */
NARAKU_EXPORTED_FUNCTION
nk_char_t nk_scheme_next(nk_scheme_t s, const uint8_t* p, size_t n);

/**
 * The tables of UTF-8 (a deterministic automaton of the valid sequences, and
 * the length of a sequence by its first byte, 0 for an invalid first byte),
 * for the inline decoding below. A state of the automaton is a row, and
 * `NK_UTF_8_TRANS_ACCEPT` and `NK_UTF_8_TRANS_FAILURE` end it.
 */
#define NK_UTF_8_TRANS_ACCEPT (-1)
#define NK_UTF_8_TRANS_FAILURE (-2)
NARAKU_EXPORTED_DATA const int8_t nk_scheme_utf_8_trans[][256];
NARAKU_EXPORTED_DATA const int8_t nk_scheme_utf_8_width[256];

/**
 * `nk_scheme_next` of `NK_SCHEME_UTF_8`, inline for hot loops
 * (performance-at-least-onigmo).
 */
NARAKU_INLINE nk_char_t nk_scheme_utf_8_next_inline(const uint8_t* p, size_t n) {
  uint8_t b0 = p[0];
  nk_char_t r = {b0, 1, NK_CHAR_VALID, 0};
  if (b0 < 0x80) {
    return r;
  }

  // The automaton, unrolled: a sequence is at most 4 bytes.
  r.code = 0;
  int8_t state = nk_scheme_utf_8_trans[0][b0];
  if (state == NK_UTF_8_TRANS_FAILURE) {
    r.status = NK_CHAR_INVALID;
    return r;
  }
  if (n < 2) {
    r.status = NK_CHAR_INCOMPLETE;
    r.missing = (uint8_t)(nk_scheme_utf_8_width[b0] - 1);
    return r;
  }
  state = nk_scheme_utf_8_trans[state][p[1]];
  if (state == NK_UTF_8_TRANS_ACCEPT) {
    r.code = ((uint32_t)(b0 & 0x1F) << 6) | (uint32_t)(p[1] & 0x3F);
    r.len = 2;
    return r;
  }
  if (state == NK_UTF_8_TRANS_FAILURE) {
    r.status = NK_CHAR_INVALID;
    return r;
  }
  if (n < 3) {
    r.status = NK_CHAR_INCOMPLETE;
    r.missing = (uint8_t)(nk_scheme_utf_8_width[b0] - 2);
    return r;
  }
  state = nk_scheme_utf_8_trans[state][p[2]];
  if (state == NK_UTF_8_TRANS_ACCEPT) {
    r.code = ((uint32_t)(b0 & 0x0F) << 12) | ((uint32_t)(p[1] & 0x3F) << 6) | (uint32_t)(p[2] & 0x3F);
    r.len = 3;
    return r;
  }
  if (state == NK_UTF_8_TRANS_FAILURE) {
    r.status = NK_CHAR_INVALID;
    return r;
  }
  if (n < 4) {
    r.status = NK_CHAR_INCOMPLETE;
    r.missing = 1;
    return r;
  }
  state = nk_scheme_utf_8_trans[state][p[3]];
  if (state != NK_UTF_8_TRANS_ACCEPT) {
    r.status = NK_CHAR_INVALID;
    return r;
  }
  r.code = ((uint32_t)(b0 & 0x07) << 18) | ((uint32_t)(p[1] & 0x3F) << 12) | ((uint32_t)(p[2] & 0x3F) << 6) |
           (uint32_t)(p[3] & 0x3F);
  r.len = 4;
  return r;
}

/**
 * The length of the UTF-8 character at `p` (`n` >= 1 bytes) without its code,
 * inline for hot loops: the length (1..4) of a valid character, 0 for an
 * invalid one, or minus the number of the missing bytes for an incomplete one.
 */
NARAKU_INLINE int nk_scheme_utf_8_length_inline(const uint8_t* p, size_t n) {
  // The automaton, unrolled as Onigmo's mbc_enc_len.
  uint8_t b0 = p[0];
  int8_t state = nk_scheme_utf_8_trans[0][b0];
  if (state < 0) {
    return state == NK_UTF_8_TRANS_ACCEPT ? 1 : 0;
  }
  if (n == 1) {
    return 1 - nk_scheme_utf_8_width[b0];
  }
  state = nk_scheme_utf_8_trans[state][p[1]];
  if (state < 0) {
    return state == NK_UTF_8_TRANS_ACCEPT ? 2 : 0;
  }
  if (n == 2) {
    return 2 - nk_scheme_utf_8_width[b0];
  }
  state = nk_scheme_utf_8_trans[state][p[2]];
  if (state < 0) {
    return state == NK_UTF_8_TRANS_ACCEPT ? 3 : 0;
  }
  if (n == 3) {
    return -1;
  }
  return nk_scheme_utf_8_trans[state][p[3]] == NK_UTF_8_TRANS_ACCEPT ? 4 : 0;
}

/**
 * An inline version of `nk_scheme_next` for hot loops. It decides ASCII bytes
 * of ASCII-compatible schemes, the bytes of `NK_SCHEME_SINGLE_BYTE`, and UTF-8
 * without a function call, and calls `nk_scheme_next` for the others.
 */
NARAKU_INLINE nk_char_t nk_scheme_next_inline(nk_scheme_t s, const uint8_t* p, size_t n) {
  // ASCII in the ASCII-compatible schemes (all but UTF-16, UTF-32 and WTF-16).
  if (
    s == NK_SCHEME_SINGLE_BYTE ||
    (p[0] < 0x80 && s != NK_SCHEME_UTF_16LE && s != NK_SCHEME_UTF_16BE && s != NK_SCHEME_UTF_32LE &&
     s != NK_SCHEME_UTF_32BE && s != NK_SCHEME_WTF_16LE && s != NK_SCHEME_WTF_16BE)
  ) {
    nk_char_t r = {p[0], 1, 0, 0};
    return r;
  }
  if (s == NK_SCHEME_UTF_8) {
    return nk_scheme_utf_8_next_inline(p, n);
  }
  // The single-byte katakana and the double-byte characters of Shift_JIS, and
  // the common double-byte characters of the EUC, Big5, GBK, GB18030 and CP949
  // schemes (the others take nk_scheme_next).
  if (s == NK_SCHEME_SHIFT_JIS) {
    uint8_t b = p[0];
    if (b >= 0xA1 && b <= 0xDF) {
      nk_char_t r = {b, 1, 0, 0};
      return r;
    }
    if (n >= 2 && ((b >= 0x81 && b <= 0x9F) || (b >= 0xE0 && b <= 0xFC))) {
      uint8_t t = p[1];
      if (t >= 0x40 && t <= 0xFC && t != 0x7F) {
        nk_char_t r = {((uint32_t)b << 8) | t, 2, 0, 0};
        return r;
      }
    }
  } else if (s == NK_SCHEME_EUC_JP || s == NK_SCHEME_EUC_KR || s == NK_SCHEME_EUC_TW) {
    // A first byte A1..FE begins a double-byte character; with a second byte
    // out of A1..FE, it is an invalid unit of one byte (a broken string, kept
    // inline as the valid characters).
    if (n >= 2 && p[0] >= 0xA1 && p[0] <= 0xFE) {
      if (p[1] >= 0xA1 && p[1] <= 0xFE) {
        nk_char_t r = {((uint32_t)p[0] << 8) | p[1], 2, 0, 0};
        return r;
      }
      nk_char_t r = {0, 1, NK_CHAR_INVALID, 0};
      return r;
    }
  } else if (s == NK_SCHEME_BIG5 || s == NK_SCHEME_BIG5_HKSCS || s == NK_SCHEME_BIG5_UAO) {
    // First bytes A1..FE (in all three), second bytes 40..7E and A1..FE.
    if (n >= 2 && p[0] >= 0xA1 && p[0] <= 0xFE && ((p[1] >= 0x40 && p[1] <= 0x7E) || (p[1] >= 0xA1 && p[1] <= 0xFE))) {
      nk_char_t r = {((uint32_t)p[0] << 8) | p[1], 2, 0, 0};
      return r;
    }
  } else if (s == NK_SCHEME_GBK || s == NK_SCHEME_GB18030) {
    uint8_t b = p[0];
    if (n >= 2 && b >= 0x81 && b <= 0xFE) {
      if (p[1] >= 0x40 && p[1] <= 0xFE && p[1] != 0x7F) {
        nk_char_t r = {((uint32_t)b << 8) | p[1], 2, 0, 0};
        return r;
      }
      // A second byte out of the trail bytes (and, in GB18030, of the digits
      // of a four-byte character): an invalid unit of one byte (a broken string).
      if (s == NK_SCHEME_GBK || p[1] < 0x30 || p[1] > 0x39) {
        nk_char_t r = {0, 1, NK_CHAR_INVALID, 0};
        return r;
      }
    } else if (b == 0xFF || (b == 0x80 && s == NK_SCHEME_GB18030)) {
      // A byte that is neither ASCII nor a first byte (0x80 is a character in GBK).
      nk_char_t r = {0, 1, NK_CHAR_INVALID, 0};
      return r;
    }
  } else if (s == NK_SCHEME_CP949) {
    // Second bytes 81..FE, and 41..5A and 61..7A (`| 0x20` folds them to 61..7A).
    if (
      n >= 2 && p[0] >= 0x81 && p[0] <= 0xFE &&
      ((p[1] >= 0x81 && p[1] <= 0xFE) || (uint8_t)((p[1] | 0x20) - 0x61) <= 0x19)
    ) {
      nk_char_t r = {((uint32_t)p[0] << 8) | p[1], 2, 0, 0};
      return r;
    }
  } else if (s == NK_SCHEME_EMACS_MULE) {
    // The official character sets: a leading code 81..8F and one byte, or
    // 90..99 and two bytes (A0..FF; the private ones take nk_scheme_next).
    uint8_t b = p[0];
    if (b >= 0x81 && b <= 0x8F && n >= 2 && p[1] >= 0xA0) {
      nk_char_t r = {((uint32_t)b << 8) | p[1], 2, 0, 0};
      return r;
    }
    if (b >= 0x90 && b <= 0x99 && n >= 3 && p[1] >= 0xA0 && p[2] >= 0xA0) {
      nk_char_t r = {((uint32_t)b << 16) | ((uint32_t)p[1] << 8) | p[2], 3, 0, 0};
      return r;
    }
  }
  // A code unit of UTF-16 out of the surrogates, and a valid one of UTF-32.
  if ((s == NK_SCHEME_UTF_16LE || s == NK_SCHEME_UTF_16BE) && n >= 2) {
    uint32_t u = s == NK_SCHEME_UTF_16LE ? ((uint32_t)p[1] << 8) | p[0] : ((uint32_t)p[0] << 8) | p[1];
    if (u < 0xD800 || u > 0xDFFF) {
      nk_char_t r = {u, 2, 0, 0};
      return r;
    }
    if (u <= 0xDBFF && n >= 4) {
      uint32_t low = s == NK_SCHEME_UTF_16LE ? ((uint32_t)p[3] << 8) | p[2] : ((uint32_t)p[2] << 8) | p[3];
      if (low >= 0xDC00 && low <= 0xDFFF) {
        nk_char_t r = {0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00), 4, 0, 0};
        return r;
      }
    }
  } else if ((s == NK_SCHEME_UTF_32LE || s == NK_SCHEME_UTF_32BE) && n >= 4) {
    uint32_t u = s == NK_SCHEME_UTF_32LE
                   ? ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0]
                   : ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
    if (u < 0xD800 || (u > 0xDFFF && u <= 0x10FFFF)) {
      nk_char_t r = {u, 4, 0, 0};
      return r;
    }
  }
  return nk_scheme_next(s, p, n);
}

/**
 * Reads the character at `p`, which must be a valid character.
 *
 * Writes its length to `*out_len` and returns its code. The behavior for an
 * invalid character is unspecified (but never reads beyond `p + n`).
 */
NARAKU_EXPORTED_FUNCTION
uint32_t nk_scheme_next_valid(nk_scheme_t s, const uint8_t* p, size_t n, size_t* out_len);

// ============================================================================
//
// Operations on a whole byte sequence
//
// ============================================================================

typedef enum {
  /** All bytes are ASCII characters (only for ASCII-compatible schemes). */
  NK_RANGE_7BIT = 0,
  /** All characters are valid. */
  NK_RANGE_VALID = 1,
  /** There is an invalid or incomplete character. */
  NK_RANGE_BROKEN = 2,
} nk_range_kind_t;

typedef struct {
  nk_range_kind_t kind;
  /** The offset of the first invalid or incomplete character, or `n` if none. */
  size_t first_invalid;
} nk_scan_t;

/**
 * Scans the whole bytes (like Ruby's coderange scan).
 */
NARAKU_EXPORTED_FUNCTION
nk_scan_t nk_scheme_scan(nk_scheme_t s, const uint8_t* p, size_t n);

/**
 * Returns the number of characters, counting each invalid unit as one character
 * (the minimal-unit advance).
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_count(nk_scheme_t s, const uint8_t* p, size_t n);

/**
 * Returns the offset of the `index`-th character (0-origin) under the
 * minimal-unit advance, or
 * `n` if there are not more than `index` characters.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_offset_of(nk_scheme_t s, const uint8_t* p, size_t n, size_t index);

/**
 * The same as `nk_scheme_count`, for bytes that are all valid characters
 * (a variant named for valid input: the caller knows the validity, e.g. Ruby's coderange VALID).
 * The result for broken bytes is unspecified (but never reads beyond `p + n`).
 *
 * For UTF-8, this counts the lead bytes a word at a time.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_count_valid(nk_scheme_t s, const uint8_t* p, size_t n);

/**
 * The same as `nk_scheme_offset_of`, for bytes that are all valid characters.
 * The result for broken bytes is unspecified (but is at most `n`).
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_offset_of_valid(nk_scheme_t s, const uint8_t* p, size_t n, size_t index);

/**
 * Returns the length of the maximal invalid subpart at `p` (used by
 * `String#scrub`): the longest prefix that can still be the start of a valid
 * character, or 1 if there is no such prefix. Returns `0` if the character at
 * `p` is valid. `n` must be at least 1.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_invalid_span(nk_scheme_t s, const uint8_t* p, size_t n);

// ============================================================================
//
// Backward scanning
//
// ============================================================================

/**
 * Returns the offset of the head of the containing sequence: the start of the
 * sequence of code units that covers the byte at `pos`, where a sequence is
 * what its first byte declares (it may be invalid or cut off by the end).
 * Returns `n` when `pos == n`. `pos` must be at most `n`.
 *
 * - UTF-8: go back over at most 3 continuation bytes; if the byte found there
 *   is a first byte whose declared length covers `pos`, that position,
 *   otherwise `pos` itself. E.g. from the 0x9F of "F0 9F" it returns the F0.
 * - Shift_JIS: the start of the sequence covering `pos`, where a byte that can
 *   be the first byte of a double-byte character declares 2 bytes. A byte that
 *   cannot be a second byte is never covered (it is its own head), as a byte
 *   that is not a continuation byte in UTF-8.
 *
 * For valid bytes, this agrees with the boundaries of the forward scan. For
 * broken bytes it may not: the forward scan is the minimal-unit advance.
 *
 * This never allocates and never fails. For a scheme with
 * `NK_SCHEME_FLAG_BACK_LINEAR`, it may scan back to `p` in the worst case.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_char_head(nk_scheme_t s, const uint8_t* p, size_t n, size_t pos);

/**
 * A cache of the heads of characters for `nk_scheme_char_head_cached`.
 *
 * The caller owns the storage of `bits` (`bits_cap` words, i.e. `bits_cap * 64`
 * offsets) and initializes the cache with `nk_head_cache_init`. A cache is
 * valid only for the same `(s, p, n)`.
 */
typedef struct {
  uint64_t* bits;
  size_t bits_cap;
  /** The heads of all characters before this offset are recorded. It is always a head. */
  size_t filled_to;
} nk_head_cache_t;

/**
 * Initializes `cache` with the storage `bits` of `bits_cap` words (zero-filled).
 */
NARAKU_EXPORTED_FUNCTION
void nk_head_cache_init(nk_head_cache_t* cache, uint64_t* bits, size_t bits_cap);

/**
 * The same as `nk_scheme_char_head`, using `cache` for schemes with
 * `NK_SCHEME_FLAG_BACK_LINEAR`. When `pos` is beyond the storage of the cache,
 * it works without the cache.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_char_head_cached(nk_scheme_t s, const uint8_t* p, size_t n, size_t pos, nk_head_cache_t* cache);

// ============================================================================
//
// Encoding
//
// ============================================================================

typedef enum {
  NK_ENCODE_OK = 0,
  /** The code is not a character of the scheme (e.g. a surrogate in UTF-8). */
  NK_ENCODE_INVALID_CODE = 1,
  /** The code is out of the range of the scheme (e.g. above U+10FFFF in UTF-8). */
  NK_ENCODE_OUT_OF_RANGE = 2,
  /** `cap` is smaller than the length. Nothing is written. */
  NK_ENCODE_NO_ROOM = 3,
} nk_encode_status_t;

typedef struct {
  /** The number of written bytes. `0` on failure, so `buf += r.len` is always safe. */
  uint8_t len;
  /** A value of `nk_encode_status_t`. */
  uint8_t status;
} nk_encode_t;

/**
 * Encodes `code` into `buf` of `cap` bytes.
 *
 * If `buf` is `NULL`, nothing is written and `len` is the length the code
 * would take (`cap` is ignored).
 */
NARAKU_EXPORTED_FUNCTION
nk_encode_t nk_scheme_encode(nk_scheme_t s, uint32_t code, uint8_t* buf, size_t cap);

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_SCHEME_H
