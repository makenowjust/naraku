/**
 * @file naraku_scheme.h
 *
 * The scheme API: conversion between byte sequences and codes (D-1, D-2).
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
 * existing values never change (D-2).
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
 * Flags of a scheme.
 */
enum {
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
};

/**
 * Constant information of a scheme.
 */
typedef struct {
  uint8_t min_len;
  uint8_t max_len;
  /** A first byte below this value is a single-byte character (0x80, 0x100 or 0). */
  uint16_t single_byte_below;
  uint32_t flags;
} nk_scheme_info_t;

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
   * scheme (rule (A) of principle 8: 1 byte for ASCII-compatible schemes).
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
 * An inline version of `nk_scheme_next` for hot loops. It decides ASCII bytes
 * of ASCII-compatible schemes and the bytes of `NK_SCHEME_SINGLE_BYTE` without
 * a function call, and calls `nk_scheme_next` for the others.
 */
static inline nk_char_t nk_scheme_next_inline(nk_scheme_t s, const uint8_t* p, size_t n) {
  if (s == NK_SCHEME_SINGLE_BYTE || (p[0] < 0x80 && (s == NK_SCHEME_UTF_8 || s == NK_SCHEME_US_ASCII))) {
    nk_char_t r = {p[0], 1, 0, 0};
    return r;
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
 * (rule (A)).
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_count(nk_scheme_t s, const uint8_t* p, size_t n);

/**
 * Returns the offset of the `index`-th character (0-origin) under rule (A), or
 * `n` if there are not more than `index` characters.
 */
NARAKU_EXPORTED_FUNCTION
size_t nk_scheme_offset_of(nk_scheme_t s, const uint8_t* p, size_t n, size_t index);

/**
 * The same as `nk_scheme_count`, for bytes that are all valid characters
 * (principle 2: the caller knows the validity, e.g. Ruby's coderange VALID).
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
 * Returns the length of the maximal invalid part at `p` (rule (B), used by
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
 * Returns the offset of the head of the character containing the byte at
 * `pos`, as decided by scanning forward from `p` under rule (A). Returns `n`
 * when `pos == n`. `pos` must be at most `n`.
 *
 * This never allocates and never fails, also for broken bytes. For a scheme
 * with `NK_SCHEME_FLAG_BACK_LINEAR`, it may scan back to `p` in the worst case.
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
