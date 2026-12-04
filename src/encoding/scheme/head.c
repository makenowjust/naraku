// Going back to the head of a character of a scheme (nk_scheme_char_head),
// and its cache for the schemes that go back linearly.

#include "common.h"

#include <string.h>  // for memset

// ============================================================================
//
// Backward scanning
//
// ============================================================================

// Backward scanning finds the head of the containing sequence: the start of the
// sequence of code units that covers `pos`, where a sequence is what its first
// byte declares, valid or not. It is not the boundary of the minimal-unit
// advance: in UTF-8, from the 0x9F of "F0 9F" it returns the F0 (the first byte
// of a 4-byte sequence that covers the 0x9F), as Onigmo's left_adjust_char_head
// does.

// The length a UTF-8 first byte declares (1 for a byte that is not a first byte).
static inline size_t utf_8_declared_len(uint8_t b) {
  int8_t width = nk_scheme_utf_8_width[b];
  return width > 0 ? (size_t)width : 1;
}

static size_t utf_8_char_head(const uint8_t* p, size_t pos) {
  // Go back over at most 3 continuation bytes to a byte that is not one.
  size_t k = 0;
  while (k < 3 && k < pos && (p[pos - k] & 0xC0) == 0x80) {
    k++;
  }
  size_t q = pos - k;
  if (q == pos || (p[q] & 0xC0) == 0x80) {
    return pos;
  }
  return q + utf_8_declared_len(p[q]) > pos ? q : pos;
}

// The length of the Shift_JIS sequence at `p[i]`: 2 for a byte that can be the
// first byte of a double-byte character, unless the next byte cannot be a
// second byte (a byte that cannot be a second byte is never covered, as a
// byte that is not a continuation byte in UTF-8); 1 otherwise.
static inline size_t shift_jis_declared_len(const uint8_t* p, size_t n, size_t i) {
  if (ink_scheme_shift_jis_first_bytes[p[i]] != 2) {
    return 1;
  }
  return i + 1 < n && ink_scheme_shift_jis_second_bytes[p[i + 1]] != 2 ? 1 : 2;
}

static size_t shift_jis_char_head(const uint8_t* p, size_t pos) {
  // A byte that cannot be a second byte is the head of its own sequence.
  if (ink_scheme_shift_jis_second_bytes[p[pos]] != 2) {
    return pos;
  }

  // If the byte before `k` cannot be the first byte of a double-byte
  // sequence, no sequence crosses `k`, so `k` is the head of a sequence.
  size_t k = pos;
  while (k > 0 && ink_scheme_shift_jis_first_bytes[p[k - 1]] == 2) {
    k--;
  }

  // Every byte from `k` to `pos` can be a second byte (as every first byte
  // can), so every sequence from `k` has 2 bytes: the head is at an even
  // distance from `k`.
  return k + ((pos - k) & ~(size_t)1);
}

// The length of the EUC-JP sequence at `p[i]`: what its first byte declares,
// up to the bytes that can be trail bytes (a byte that cannot be one is never
// covered).
static inline size_t euc_jp_declared_len(const uint8_t* p, size_t n, size_t i) {
  uint8_t b = p[i];
  size_t declared = b == 0x8F ? 3 : (b == 0x8E || is_euc_trail(b)) ? 2 : 1;
  size_t len = 1;
  while (len < declared && i + len < n && is_euc_trail(p[i + len])) {
    len++;
  }
  return i + len >= n ? declared : len;
}

static size_t euc_jp_char_head(const uint8_t* p, size_t n, size_t pos) {
  if (!is_euc_trail(p[pos])) {
    return pos;
  }
  // The run of trail bytes, and the SS2 or SS3 before it.
  size_t k = pos;
  while (k > 0 && is_euc_trail(p[k - 1])) {
    k--;
  }
  if (k > 0 && (p[k - 1] == 0x8E || p[k - 1] == 0x8F)) {
    k--;
    size_t len = euc_jp_declared_len(p, n, k);
    if (k + len > pos) {
      return k;
    }
    k += len;
  }
  // Every sequence in the run of trail bytes up to `pos` has 2 bytes: the
  // head is at an even distance from `k`.
  return k + ((pos - k) & ~(size_t)1);
}

// The length of the sequence at `p[i]` in a double-byte scheme (as
// shift_jis_declared_len).
static inline size_t dbcs_declared_len(nk_scheme_t s, const uint8_t* p, size_t n, size_t i) {
  if (dbcs_single(s, p[i]) || !dbcs_first(s, p[i])) {
    return 1;
  }
  return i + 1 < n && !dbcs_second(s, p[i + 1]) ? 1 : 2;
}

static size_t dbcs_char_head(nk_scheme_t s, const uint8_t* p, size_t pos) {
  if (!dbcs_second(s, p[pos])) {
    return pos;
  }

  // The run of the bytes before `pos` that can be both first bytes and second
  // bytes: A1..FE, and 81..FE in GBK and CP949. (Every first byte of EUC-KR,
  // Big5, GBK and CP949 can be a second byte; the first bytes of Big5-HKSCS
  // and Big5-UAO below A1 cannot.)
  uint8_t lo = s == NK_SCHEME_GBK || s == NK_SCHEME_CP949 ? 0x81 : 0xA1;
  uint8_t width = (uint8_t)(0xFE - lo);
  size_t k = pos;
  while (k > 0 && (uint8_t)(p[k - 1] - lo) <= width) {
    k--;
  }

  // If the byte before `k` cannot be a first byte, no sequence crosses `k`. If
  // it is a first byte that cannot be a second byte, no sequence before it
  // covers it, so a sequence starts at it.
  if (k > 0 && dbcs_first(s, p[k - 1])) {
    k--;
  }

  // Every byte from `k` to `pos - 1` is a first byte, and every byte after `k`
  // up to `pos` can be a second byte, so every sequence from `k` has 2 bytes:
  // the head is at an even distance from `k`.
  return k + ((pos - k) & ~(size_t)1);
}

// A byte of GB18030 that can be the first byte of a double-byte or a
// four-byte sequence (and its third byte).
static inline bool is_gb18030_lead(uint8_t b) {
  return b >= 0x81 && b <= 0xFE;
}

// The length of the GB18030 sequence at `p[i]`: up to the bytes that can
// continue it (a byte that cannot is never covered), or what it declares at
// the end of the bytes.
static inline size_t gb18030_declared_len(const uint8_t* p, size_t n, size_t i) {
  if (p[i] < 0x81 || p[i] > 0xFE) {
    return 1;
  }
  if (i + 1 >= n) {
    return 2;
  }
  if (dbcs_second(NK_SCHEME_GB18030, p[i + 1])) {
    return 2;
  }
  if (!is_gb18030_digit(p[i + 1])) {
    return 1;
  }
  if (i + 2 >= n) {
    return 4;
  }
  if (p[i + 2] < 0x81 || p[i + 2] > 0xFE) {
    return 2;
  }
  if (i + 3 >= n) {
    return 4;
  }
  return is_gb18030_digit(p[i + 3]) ? 4 : 3;
}

static size_t gb18030_char_head(const uint8_t* p, size_t n, size_t pos) {
  if (!dbcs_second(NK_SCHEME_GB18030, p[pos]) && !is_gb18030_digit(p[pos])) {
    return pos;
  }

  // A sequence crosses `k` only if the byte before `k` is its first byte or
  // third byte (81..FE), or its second byte (30..39 after 81..FE).
  size_t k = pos;
  while (k > 0 && is_gb18030_lead(p[k - 1])) {
    k--;
  }
  if (k < 2 || !is_gb18030_digit(p[k - 1]) || !is_gb18030_lead(p[k - 2])) {
    // No sequence crosses `k`. Every byte from `k` to `pos - 1` is 81..FE,
    // which can also be a second byte, so every sequence from `k` has 2 bytes
    // (but one from `pos - 1`, which covers `pos` anyway, as `pos` is a second
    // byte or 30..39): the head is at an even distance from `k`.
    return k + ((pos - k) & ~(size_t)1);
  }

  // The run goes on over a second byte of a four-byte sequence (30..39): walk
  // from the start of the run while the head is not after the last 30..39,
  // then by the parity from the head, as above.
  size_t last_digit = k - 1;
  while (k > 0 && (is_gb18030_lead(p[k - 1]) || (is_gb18030_digit(p[k - 1]) && k >= 2 && is_gb18030_lead(p[k - 2])))) {
    k--;
  }
  size_t i = k;
  while (i <= last_digit) {
    size_t len = gb18030_declared_len(p, n, i);
    if (i + len > pos) {
      return i;
    }
    i += len;
  }
  return i + ((pos - i) & ~(size_t)1);
}

// The length of the EUC-TW sequence at `p[i]` (as euc_jp_declared_len).
static inline size_t euc_tw_declared_len(const uint8_t* p, size_t n, size_t i) {
  uint8_t b = p[i];
  size_t declared = b == 0x8E ? 4 : is_euc_trail(b) ? 2 : 1;
  size_t len = 1;
  while (len < declared && i + len < n &&
         (declared == 4 && len == 1 ? is_euc_tw_plane(p[i + len]) : is_euc_trail(p[i + len]))) {
    len++;
  }
  return i + len >= n ? declared : len;
}

static size_t euc_tw_char_head(const uint8_t* p, size_t n, size_t pos) {
  if (!is_euc_trail(p[pos])) {
    return pos;
  }
  size_t k = pos;
  while (k > 0 && is_euc_trail(p[k - 1])) {
    k--;
  }
  if (k > 0 && p[k - 1] == 0x8E) {
    k--;
  }
  size_t i = k;
  while (i < pos) {
    size_t len = euc_tw_declared_len(p, n, i);
    if (i + len > pos) {
      return i;
    }
    i += len;
  }
  return pos;
}

// The length of the Emacs-Mule sequence at `p[i]`: up to the bytes that can
// continue it, or what its leading code declares at the end of the bytes.
static inline size_t emacs_mule_declared_len(const uint8_t* p, size_t n, size_t i) {
  uint8_t lo;
  uint8_t hi;
  size_t declared = emacs_mule_declared(p[i], &lo, &hi);
  size_t len = 1;
  while (len < declared && i + len < n &&
         (len == 1 ? p[i + len] >= lo && p[i + len] <= hi : is_emacs_mule_trail(p[i + len]))) {
    len++;
  }
  return i + len >= n ? declared : len;
}

// Emacs-Mule is self-synchronizing (the leading codes 80..9F, the other bytes
// A0..FF): go back over at most 3 bytes A0..FF to a leading code.
static size_t emacs_mule_char_head(const uint8_t* p, size_t n, size_t pos) {
  size_t k = 0;
  while (k < 3 && k < pos && is_emacs_mule_trail(p[pos - k])) {
    k++;
  }
  size_t q = pos - k;
  if (q == pos || is_emacs_mule_trail(p[q])) {
    return pos;
  }
  return q + emacs_mule_declared_len(p, n, q) > pos ? q : pos;
}

// The length of the sequence at `p[i]` (for the cache of the schemes with
// NK_SCHEME_FLAG_BACK_LINEAR).
static inline size_t declared_len(nk_scheme_t s, const uint8_t* p, size_t n, size_t i) {
  switch (s) {
    case NK_SCHEME_SHIFT_JIS:
      return shift_jis_declared_len(p, n, i);
    case NK_SCHEME_EUC_JP:
      return euc_jp_declared_len(p, n, i);
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
    case NK_SCHEME_GBK:
    case NK_SCHEME_CP949:
      return dbcs_declared_len(s, p, n, i);
    case NK_SCHEME_GB18030:
      return gb18030_declared_len(p, n, i);
    case NK_SCHEME_EUC_TW:
      return euc_tw_declared_len(p, n, i);
    default:
      return 1;
  }
}

size_t nk_scheme_char_head(nk_scheme_t s, const uint8_t* p, size_t n, size_t pos) {
  if (pos >= n) {
    return n;
  }

  switch (s) {
    case NK_SCHEME_UTF_8:
      return utf_8_char_head(p, pos);
    case NK_SCHEME_SHIFT_JIS:
      return shift_jis_char_head(p, pos);
    case NK_SCHEME_EUC_JP:
      return euc_jp_char_head(p, n, pos);
    case NK_SCHEME_EUC_KR:
    case NK_SCHEME_BIG5:
    case NK_SCHEME_BIG5_HKSCS:
    case NK_SCHEME_BIG5_UAO:
    case NK_SCHEME_GBK:
    case NK_SCHEME_CP949:
      return dbcs_char_head(s, p, pos);
    case NK_SCHEME_GB18030:
      return gb18030_char_head(p, n, pos);
    case NK_SCHEME_EUC_TW:
      return euc_tw_char_head(p, n, pos);
    case NK_SCHEME_EMACS_MULE:
      return emacs_mule_char_head(p, n, pos);
    case NK_SCHEME_UTF_16LE:
    case NK_SCHEME_UTF_16BE:
    {
      // The unit of `pos` (from the start), and the high surrogate before a
      // low one (a unit that is not a low surrogate is never covered).
      bool big = s == NK_SCHEME_UTF_16BE;
      size_t unit = pos & ~(size_t)1;
      if (
        unit >= 2 && unit + 2 <= n && IS_LOW_SURROGATE(unit16(p + unit, big)) &&
        IS_HIGH_SURROGATE(unit16(p + unit - 2, big))
      ) {
        return unit - 2;
      }
      return unit;
    }
    case NK_SCHEME_UTF_32LE:
    case NK_SCHEME_UTF_32BE:
      return pos & ~(size_t)3;
    case NK_SCHEME_WTF_16LE:
    case NK_SCHEME_WTF_16BE:
    {
      bool big = s == NK_SCHEME_WTF_16BE;
      size_t unit = pos & ~(size_t)1;
      if (
        unit >= 2 && unit + 2 <= n && IS_LOW_SURROGATE(unit16(p + unit, big)) &&
        IS_HIGH_SURROGATE(unit16(p + unit - 2, big))
      ) {
        return unit - 2;
      }
      return unit;
    }
    case NK_SCHEME_WTF_8:
      return utf_8_char_head(p, pos);
    case NK_SCHEME_CESU_8:
    {
      // As UTF-8 (without 4-byte sequences), and the 3 bytes of a low
      // surrogate (ED B0..BF and a continuation byte) go back to the 3 bytes of
      // a high surrogate before them (the 6 bytes of a supplementary character).
      size_t q = p[utf_8_char_head(p, pos)] >= 0xF0 ? pos : utf_8_char_head(p, pos);
      if (
        q >= 3 && q + 2 < n && p[q] == 0xED && p[q + 1] >= 0xB0 && p[q + 1] <= 0xBF && is_cont(p[q + 2]) &&
        p[q - 3] == 0xED && p[q - 2] >= 0xA0 && p[q - 2] <= 0xAF && is_cont(p[q - 1])
      ) {
        return q - 3;
      }
      return q;
    }
    default:
      // Single-byte schemes, and unimplemented ones (every byte is a sequence
      // of length 1).
      return pos;
  }
}

void nk_head_cache_init(nk_head_cache_t* cache, uint64_t* bits, size_t bits_cap) {
  cache->bits = bits;
  cache->bits_cap = bits != NULL ? bits_cap : 0;
  cache->filled_to = 0;
  if (cache->bits_cap > 0) {
    memset(bits, 0, bits_cap * sizeof(uint64_t));
  }
}

static inline bool head_cache_get(const nk_head_cache_t* cache, size_t offset) {
  return (cache->bits[offset / 64] & ((uint64_t)1 << (offset % 64))) != 0;
}

size_t nk_scheme_char_head_cached(nk_scheme_t s, const uint8_t* p, size_t n, size_t pos, nk_head_cache_t* cache) {
  if (pos >= n) {
    return n;
  }

  const nk_scheme_info_t* info = &ink_scheme_info_table[s];
  if (
    (info->flags & NK_SCHEME_FLAG_BACK_LINEAR) == 0 || (info->flags & NK_SCHEME_FLAG_UNIMPLEMENTED) != 0 ||
    cache == NULL || cache->bits_cap == 0
  ) {
    return nk_scheme_char_head(s, p, n, pos);
  }

  size_t limit = cache->bits_cap * 64;
  if (pos >= limit) {
    return nk_scheme_char_head(s, p, n, pos);
  }

  size_t i = cache->filled_to;
  while (i <= pos) {
    cache->bits[i / 64] |= (uint64_t)1 << (i % 64);
    i += declared_len(s, p, n, i);
  }
  if (i > cache->filled_to) {
    cache->filled_to = i;
  }

  for (size_t k = 0; k < info->max_len && k <= pos; k++) {
    if (head_cache_get(cache, pos - k)) {
      return pos - k;
    }
  }
  return pos;
}
