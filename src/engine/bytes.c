// The searches of bytes for the prefilters (engine_bytes.h), by SIMD where
// it is the baseline of the target:
//
// - on x86-64, by SSE2, which every processor of x86-64 has;
// - on AArch64 (little endian), by NEON, which every processor of AArch64
//   has;
// - elsewhere, or if the host defines NARAKU_NO_SIMD, by the scalar versions
//   alone.
//
// A search reads the string in blocks of 16 bytes while 16 positions are
// left in its range (the search for a pair of bytes four blocks at a time
// first), and the rest byte by byte: it reads no byte past the range that
// the caller gives. Of a block, it compares each byte with the
// bytes it looks for, and takes the first position found from the mask of
// the comparisons, by the lowest bit set: one bit for each byte with SSE2
// (`_mm_movemask_epi8`), and four with NEON, which has no such instruction
// (the comparisons, 0 or 0xFF for each byte, narrowed to four bits each by
// `vshrn_n_u16(..., 4)`).
//
// Where the first byte of a pair is rare, `memchr` of the C library finds it
// faster than the search for the pair finds the pair: it reads more bytes at
// a time (32 at once by AVX2 in glibc on the processors that have it). The
// adaptive search for a pair goes by it there, and by the pair where the
// first byte is common.
//
// The search for a set of literals by Teddy (`ink_teddy_t`) looks up the
// masks of the nibbles of 16 bytes at once, by a shuffle of the bytes of a
// table: `pshufb` of SSSE3, which is not in the baseline of x86-64, so the
// function that has it is compiled for SSSE3 alone (GCC and Clang), and the
// tables of a set tell whether the processor has it, as their making finds
// out; and `vqtbl1q_u8` of NEON. The other targets have the scalar version.
//
// The scalar versions are always compiled: the tests compare the searches
// with them.

#include <naraku/internal/engine_bytes.h>

#include <string.h>

#if !defined(NARAKU_NO_SIMD) && (defined(__x86_64__) || defined(_M_X64))
#define SIMD_SSE2 1
#include <emmintrin.h>
#if defined(__GNUC__) || defined(__clang__)
#define SIMD_SSSE3 1
#include <tmmintrin.h>
#endif
#elif !defined(NARAKU_NO_SIMD) && (defined(__aarch64__) || defined(_M_ARM64)) && !defined(__AARCH64EB__)
#define SIMD_NEON 1
#include <arm_neon.h>
#endif

#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#endif

// ============================================================================
//
// The lowest bits set
//
// ============================================================================

#if defined(SIMD_SSE2)
// The index of the lowest bit set of `x` (not 0).
static inline unsigned ctz32(uint32_t x) {
#if defined(__GNUC__) || defined(__clang__)
  return (unsigned)__builtin_ctz(x);
#elif defined(_MSC_VER)
  unsigned long i;
  _BitScanForward(&i, x);
  return (unsigned)i;
#else
  unsigned i = 0;
  while ((x & 1) == 0) {
    x >>= 1;
    i++;
  }
  return i;
#endif
}
#endif

#if defined(SIMD_NEON)
// The index of the lowest bit set of `x` (not 0).
static inline unsigned ctz64(uint64_t x) {
#if defined(__GNUC__) || defined(__clang__)
  return (unsigned)__builtin_ctzll(x);
#elif defined(_MSC_VER)
  unsigned long i;
  _BitScanForward64(&i, x);
  return (unsigned)i;
#else
  unsigned i = 0;
  while ((x & 1) == 0) {
    x >>= 1;
    i++;
  }
  return i;
#endif
}

// The mask of the comparisons of a block (each byte 0 or 0xFF): four bits
// for each byte, from the first byte in the lowest bits.
static inline uint64_t neon_mask(uint8x16_t eq) {
  return vget_lane_u64(vreinterpret_u64_u8(vshrn_n_u16(vreinterpretq_u16_u8(eq), 4)), 0);
}
#endif

// ============================================================================
//
// The scalar versions
//
// ============================================================================

size_t ink_find_byte2_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2) {
  size_t at = from;
  while (at < len && str[at] != b1 && str[at] != b2) {
    at++;
  }
  return at < len ? at : len;
}

size_t ink_find_byte3_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3) {
  size_t at = from;
  while (at < len && str[at] != b1 && str[at] != b2 && str[at] != b3) {
    at++;
  }
  return at < len ? at : len;
}

size_t ink_find_pair_scalar(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  size_t at = from;
  while (at < end && (str[at + k1] != b1 || str[at + k2] != b2)) {
    at++;
  }
  return at < end ? at : end;
}

// ============================================================================
//
// The searches
//
// ============================================================================

size_t ink_find_byte2(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2) {
  size_t at = from;
#if defined(SIMD_SSE2)
  const __m128i v1 = _mm_set1_epi8((char)b1);
  const __m128i v2 = _mm_set1_epi8((char)b2);
  while (at < len && len - at >= 16) {
    __m128i x = _mm_loadu_si128((const __m128i*)(const void*)(str + at));
    __m128i eq = _mm_or_si128(_mm_cmpeq_epi8(x, v1), _mm_cmpeq_epi8(x, v2));
    uint32_t mask = (uint32_t)_mm_movemask_epi8(eq);
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
#elif defined(SIMD_NEON)
  const uint8x16_t v1 = vdupq_n_u8(b1);
  const uint8x16_t v2 = vdupq_n_u8(b2);
  while (at < len && len - at >= 16) {
    uint8x16_t x = vld1q_u8(str + at);
    uint64_t mask = neon_mask(vorrq_u8(vceqq_u8(x, v1), vceqq_u8(x, v2)));
    if (mask != 0) {
      return at + (ctz64(mask) >> 2);
    }
    at += 16;
  }
#endif
  return ink_find_byte2_scalar(str, len, at, b1, b2);
}

size_t ink_find_byte3(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3) {
  size_t at = from;
#if defined(SIMD_SSE2)
  const __m128i v1 = _mm_set1_epi8((char)b1);
  const __m128i v2 = _mm_set1_epi8((char)b2);
  const __m128i v3 = _mm_set1_epi8((char)b3);
  while (at < len && len - at >= 16) {
    __m128i x = _mm_loadu_si128((const __m128i*)(const void*)(str + at));
    __m128i eq = _mm_or_si128(_mm_or_si128(_mm_cmpeq_epi8(x, v1), _mm_cmpeq_epi8(x, v2)), _mm_cmpeq_epi8(x, v3));
    uint32_t mask = (uint32_t)_mm_movemask_epi8(eq);
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
#elif defined(SIMD_NEON)
  const uint8x16_t v1 = vdupq_n_u8(b1);
  const uint8x16_t v2 = vdupq_n_u8(b2);
  const uint8x16_t v3 = vdupq_n_u8(b3);
  while (at < len && len - at >= 16) {
    uint8x16_t x = vld1q_u8(str + at);
    uint64_t mask = neon_mask(vorrq_u8(vorrq_u8(vceqq_u8(x, v1), vceqq_u8(x, v2)), vceqq_u8(x, v3)));
    if (mask != 0) {
      return at + (ctz64(mask) >> 2);
    }
    at += 16;
  }
#endif
  return ink_find_byte3_scalar(str, len, at, b1, b2, b3);
}

#if defined(SIMD_SSE2)
// The comparisons of the block of the positions from `p` (0xFF for each
// position whose bytes at the offsets `k1` and `k2` are those of `v1` and
// `v2`).
static inline __m128i sse2_pair_block(const uint8_t* p, size_t k1, __m128i v1, size_t k2, __m128i v2) {
  __m128i x1 = _mm_loadu_si128((const __m128i*)(const void*)(p + k1));
  __m128i x2 = _mm_loadu_si128((const __m128i*)(const void*)(p + k2));
  return _mm_and_si128(_mm_cmpeq_epi8(x1, v1), _mm_cmpeq_epi8(x2, v2));
}
#elif defined(SIMD_NEON)
// The same as `sse2_pair_block`.
static inline uint8x16_t neon_pair_block(const uint8_t* p, size_t k1, uint8x16_t v1, size_t k2, uint8x16_t v2) {
  return vandq_u8(vceqq_u8(vld1q_u8(p + k1), v1), vceqq_u8(vld1q_u8(p + k2), v2));
}
#endif

// The search for a pair (`ink_find_pair`), inline in the adaptive search.
static inline size_t
find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  if (from >= end) {
    return end;
  }
  size_t at = from;
  // A block of the positions from `at` reads the bytes up to `at + 15 + k1`
  // and `at + 15 + k2`, those of the position `at + 15`, below `end`. The
  // blocks of the first 256 positions go one at a time, for a pair near
  // `from` (a loop of four blocks at a time would read more blocks past it,
  // and leave more loops by a jump that the processor did not foresee); then
  // four blocks at a time while 64 positions are left, with one test of their
  // comparisons together; then one at a time.
  size_t near = end - at > 256 ? at + 256 : end;
#if defined(SIMD_SSE2)
  const __m128i v1 = _mm_set1_epi8((char)b1);
  const __m128i v2 = _mm_set1_epi8((char)b2);
  while (near - at >= 16) {
    uint32_t mask = (uint32_t)_mm_movemask_epi8(sse2_pair_block(str + at, k1, v1, k2, v2));
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
  while (end - at >= 64) {
    __m128i e0 = sse2_pair_block(str + at, k1, v1, k2, v2);
    __m128i e1 = sse2_pair_block(str + at + 16, k1, v1, k2, v2);
    __m128i e2 = sse2_pair_block(str + at + 32, k1, v1, k2, v2);
    __m128i e3 = sse2_pair_block(str + at + 48, k1, v1, k2, v2);
    if (_mm_movemask_epi8(_mm_or_si128(_mm_or_si128(e0, e1), _mm_or_si128(e2, e3))) != 0) {
      uint32_t mask = (uint32_t)_mm_movemask_epi8(e0) | ((uint32_t)_mm_movemask_epi8(e1) << 16);
      if (mask != 0) {
        return at + ctz32(mask);
      }
      mask = (uint32_t)_mm_movemask_epi8(e2) | ((uint32_t)_mm_movemask_epi8(e3) << 16);
      return at + 32 + ctz32(mask);
    }
    at += 64;
  }
  while (end - at >= 16) {
    uint32_t mask = (uint32_t)_mm_movemask_epi8(sse2_pair_block(str + at, k1, v1, k2, v2));
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
#elif defined(SIMD_NEON)
  const uint8x16_t v1 = vdupq_n_u8(b1);
  const uint8x16_t v2 = vdupq_n_u8(b2);
  while (near - at >= 16) {
    uint64_t mask = neon_mask(neon_pair_block(str + at, k1, v1, k2, v2));
    if (mask != 0) {
      return at + (ctz64(mask) >> 2);
    }
    at += 16;
  }
  while (end - at >= 64) {
    uint8x16_t e[4];
    for (size_t j = 0; j < 4; j++) {
      e[j] = neon_pair_block(str + at + 16 * j, k1, v1, k2, v2);
    }
    if (neon_mask(vorrq_u8(vorrq_u8(e[0], e[1]), vorrq_u8(e[2], e[3]))) != 0) {
      for (size_t j = 0; j < 3; j++) {
        uint64_t mask = neon_mask(e[j]);
        if (mask != 0) {
          return at + 16 * j + (ctz64(mask) >> 2);
        }
      }
      return at + 48 + (ctz64(neon_mask(e[3])) >> 2);
    }
    at += 64;
  }
  while (end - at >= 16) {
    uint64_t mask = neon_mask(neon_pair_block(str + at, k1, v1, k2, v2));
    if (mask != 0) {
      return at + (ctz64(mask) >> 2);
    }
    at += 16;
  }
#else
  (void)near;
#endif
  return ink_find_pair_scalar(str, at, end, k1, b1, k2, b2);
}

size_t ink_find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  return find_pair(str, from, end, k1, b1, k2, b2);
}

// The adaptive searches of a pair (`ink_find_pair_adaptive`). A position
// that `memchr` finds takes as long as the search by the pair takes to read
// `PAIR_COST` bytes more than `memchr` (the call of `memchr` again after it,
// and the comparison of the second byte). The bytes read by the first byte
// pay for the positions found, at most `PAIR_MAX_CREDIT` bytes read before
// them, so that a part of the string where the first byte is common goes by
// the pair soon after the parts before it.
//
// The searches begin by the pair, for `INK_PAIR_START_SPAN` bytes: where
// the first byte is common, a literal or a pair is often found in them, and
// `memchr` is not called at all. By the first byte after them, a position
// found in less than `PAIR_COST` bytes sends them back to the pair. The
// spans by the pair after a position found by the first byte are from
// `PAIR_FIRST_SPAN` bytes, twice as long each time, up to `PAIR_MAX_SPAN`:
// as the searches go by the first byte again after a span, they find out
// whether it is still common at the cost of a position found, less and less
// often where it is. A span ends at a whole number of blocks from where the
// search by the pair begins (`ink_pair_span_end`).
#define PAIR_COST 256
#define PAIR_MAX_CREDIT (16 * PAIR_COST)
#define PAIR_FIRST_SPAN 2048
#define PAIR_MAX_SPAN ((size_t)1 << 20)

size_t ink_find_pair_adaptive_rest(
  ink_pair_scan_t* scan,
  const uint8_t* str,
  size_t from,
  size_t end,
  size_t k1,
  uint8_t b1,
  size_t k2,
  uint8_t b2
) {
  size_t at = from;
  while (at < end) {
    if (scan->by_pair) {
      if (at < scan->pair_until) {
        size_t until = ink_pair_span_end(at, scan->pair_until, end);
        at = find_pair(str, at, until, k1, b1, k2, b2);
        if (at < until || at == end) {
          return at;
        }
      }
      // The span ends: by the first byte again, with the credit left.
      scan->by_pair = false;
      continue;
    }
    // The positions `i` in `[at, end)` have their bytes `i + k1` in the string.
    const uint8_t* found = memchr(str + at + k1, b1, end - at);
    if (found == NULL) {
      return end;
    }
    size_t i = (size_t)(found - str) - k1;
    size_t read = i - at;
    size_t credit = read < PAIR_MAX_CREDIT - scan->credit ? scan->credit + read : PAIR_MAX_CREDIT;
    if (credit >= PAIR_COST) {
      scan->credit = credit - PAIR_COST;
    } else {
      // The first byte is common here: by the pair for a span after `i`.
      size_t span = scan->span != 0 ? scan->span : PAIR_FIRST_SPAN;
      scan->by_pair = true;
      scan->credit = credit;
      scan->pair_until = span < SIZE_MAX - i - 1 ? i + 1 + span : SIZE_MAX;
      scan->span = span < PAIR_MAX_SPAN ? 2 * span : PAIR_MAX_SPAN;
    }
    if (str[i + k2] == b2) {
      return i;
    }
    at = i + 1;
  }
  return end;
}

// ============================================================================
//
// Teddy
//
// ============================================================================

bool ink_teddy_valid(const uint8_t* lits, size_t len) {
  size_t n = 0;
  for (size_t at = 0; at < len; at += 1 + (size_t)lits[at]) {
    if (lits[at] == 0 || lits[at] > len - at - 1 || n == INK_TEDDY_MAX_LITERALS) {
      return false;
    }
    n++;
  }
  return n >= INK_TEDDY_MIN_LITERALS;
}

// The order of the literals at `a` and `b` of the string (their lengths
// there): by their bytes, a prefix of another first.
static int compare_literals(const uint8_t* lits, size_t a, size_t b) {
  size_t na = lits[a];
  size_t nb = lits[b];
  int c = memcmp(lits + a + 1, lits + b + 1, na < nb ? na : nb);
  return c != 0 ? c : (na > nb) - (na < nb);
}

// Whether the processor has SSSE3.
static bool has_ssse3(void) {
#if defined(SIMD_SSSE3)
  __builtin_cpu_init();
  return __builtin_cpu_supports("ssse3") != 0;
#else
  return false;
#endif
}

void ink_teddy_init(ink_teddy_t* teddy, const uint8_t* lits, size_t len) {
  memset(teddy, 0, sizeof(*teddy));
  // The literals by their order, sorted by insertion (they are few).
  size_t at[INK_TEDDY_MAX_LITERALS];
  size_t n = 0;
  size_t shortest = SIZE_MAX;
  for (size_t i = 0; i < len; i += 1 + (size_t)lits[i]) {
    size_t j = n++;
    while (j > 0 && compare_literals(lits, at[j - 1], i) > 0) {
      at[j] = at[j - 1];
      j--;
    }
    at[j] = i;
    shortest = lits[i] < shortest ? lits[i] : shortest;
  }
  teddy->num_masks = (uint32_t)(shortest < INK_TEDDY_MAX_MASKS ? shortest : INK_TEDDY_MAX_MASKS);
  for (size_t i = 0; i < n; i++) {
    teddy->offsets[i] = (uint16_t)(at[i] + 1);
    teddy->lens[i] = lits[at[i]];
  }
  // Runs of the literals in turn, as even as they can be (at most one in a
  // bucket for up to 8 literals).
  for (size_t b = 0; b <= INK_TEDDY_BUCKETS; b++) {
    teddy->begins[b] = (uint8_t)(b * n / INK_TEDDY_BUCKETS);
  }
  for (size_t b = 0; b < INK_TEDDY_BUCKETS; b++) {
    for (size_t i = teddy->begins[b]; i < teddy->begins[b + 1]; i++) {
      const uint8_t* lit = lits + teddy->offsets[i];
      for (size_t j = 0; j < teddy->num_masks; j++) {
        teddy->lo[j][lit[j] & 15] |= (uint8_t)(1U << b);
        teddy->hi[j][lit[j] >> 4] |= (uint8_t)(1U << b);
      }
    }
  }
  teddy->ssse3 = has_ssse3();
}

// Whether a literal of the buckets `bits` is at `at` (whole, before `len`).
static inline bool
teddy_verify(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t at, uint32_t bits) {
  for (size_t b = 0; b < INK_TEDDY_BUCKETS; b++) {
    if (((bits >> b) & 1) == 0) {
      continue;
    }
    for (size_t i = teddy->begins[b]; i < teddy->begins[b + 1]; i++) {
      // The first byte before the call of `memcmp` for the rest.
      size_t n = teddy->lens[i];
      const uint8_t* lit = lits + teddy->offsets[i];
      if (n <= len - at && str[at] == lit[0] && (n == 1 || memcmp(str + at + 1, lit + 1, n - 1) == 0)) {
        return true;
      }
    }
  }
  return false;
}

size_t
ink_teddy_find_scalar(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  size_t m = teddy->num_masks;
  // A literal has at least `m` bytes.
  for (size_t at = from; at < len && len - at >= m; at++) {
    uint32_t bits = 0xFF;
    for (size_t j = 0; j < m; j++) {
      uint8_t c = str[at + j];
      bits &= (uint32_t)(teddy->lo[j][c & 15] & teddy->hi[j][c >> 4]);
    }
    if (bits != 0 && teddy_verify(teddy, lits, str, len, at, bits)) {
      return at;
    }
  }
  return SIZE_MAX;
}

// A block of the positions from `at` reads the bytes up to `at + 15 + m - 1`
// for the fingerprints of `m` bytes, so the blocks go while `15 + m` bytes
// are left. Its lanes with buckets in common are compared from the first, so
// that the first literal found is the first in the string.

#if defined(SIMD_SSSE3)
__attribute__((target("ssse3"))) static size_t
teddy_find_ssse3(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  size_t m = teddy->num_masks;
  __m128i lo[INK_TEDDY_MAX_MASKS];
  __m128i hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = _mm_loadu_si128((const __m128i*)(const void*)teddy->lo[j]);
    hi[j] = _mm_loadu_si128((const __m128i*)(const void*)teddy->hi[j]);
  }
  const __m128i nibble = _mm_set1_epi8(0x0F);
  const __m128i zero = _mm_setzero_si128();
  size_t at = from;
  while (at < len && len - at >= 15 + m) {
    __m128i res = _mm_set1_epi8((char)0xFF);
    for (size_t j = 0; j < m; j++) {
      __m128i x = _mm_loadu_si128((const __m128i*)(const void*)(str + at + j));
      __m128i l = _mm_shuffle_epi8(lo[j], _mm_and_si128(x, nibble));
      __m128i h = _mm_shuffle_epi8(hi[j], _mm_and_si128(_mm_srli_epi16(x, 4), nibble));
      res = _mm_and_si128(res, _mm_and_si128(l, h));
    }
    uint32_t mask = ~(uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(res, zero)) & 0xFFFF;
    if (mask != 0) {
      uint8_t lanes[16];
      _mm_storeu_si128((__m128i*)(void*)lanes, res);
      while (mask != 0) {
        unsigned i = ctz32(mask);
        mask &= mask - 1;
        if (teddy_verify(teddy, lits, str, len, at + i, lanes[i])) {
          return at + i;
        }
      }
    }
    at += 16;
  }
  return ink_teddy_find_scalar(teddy, lits, str, len, at);
}
#endif

#if defined(SIMD_NEON)
static size_t
teddy_find_neon(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  size_t m = teddy->num_masks;
  uint8x16_t lo[INK_TEDDY_MAX_MASKS];
  uint8x16_t hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = vld1q_u8(teddy->lo[j]);
    hi[j] = vld1q_u8(teddy->hi[j]);
  }
  const uint8x16_t nibble = vdupq_n_u8(0x0F);
  size_t at = from;
  while (at < len && len - at >= 15 + m) {
    uint8x16_t res = vdupq_n_u8(0xFF);
    for (size_t j = 0; j < m; j++) {
      uint8x16_t x = vld1q_u8(str + at + j);
      uint8x16_t l = vqtbl1q_u8(lo[j], vandq_u8(x, nibble));
      uint8x16_t h = vqtbl1q_u8(hi[j], vshrq_n_u8(x, 4));
      res = vandq_u8(res, vandq_u8(l, h));
    }
    uint64_t mask = neon_mask(vtstq_u8(res, res));
    if (mask != 0) {
      uint8_t lanes[16];
      vst1q_u8(lanes, res);
      while (mask != 0) {
        unsigned i = ctz64(mask) >> 2;
        mask &= ~(UINT64_C(0xF) << (4 * i));
        if (teddy_verify(teddy, lits, str, len, at + i, lanes[i])) {
          return at + i;
        }
      }
    }
    at += 16;
  }
  return ink_teddy_find_scalar(teddy, lits, str, len, at);
}
#endif

size_t ink_teddy_find(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
#if defined(SIMD_SSSE3)
  if (teddy->ssse3) {
    return teddy_find_ssse3(teddy, lits, str, len, from);
  }
  return ink_teddy_find_scalar(teddy, lits, str, len, from);
#elif defined(SIMD_NEON)
  return teddy_find_neon(teddy, lits, str, len, from);
#else
  return ink_teddy_find_scalar(teddy, lits, str, len, from);
#endif
}
