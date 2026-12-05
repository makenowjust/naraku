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
// left in its range, and the rest byte by byte: it reads no byte past the
// range that the caller gives. Of a block, it compares each byte with the
// bytes it looks for, and takes the first position found from the mask of
// the comparisons, by the lowest bit set: one bit for each byte with SSE2
// (`_mm_movemask_epi8`), and four with NEON, which has no such instruction
// (the comparisons, 0 or 0xFF for each byte, narrowed to four bits each by
// `vshrn_n_u16(..., 4)`).
//
// The scalar versions are always compiled: the tests compare the searches
// with them.

#include <naraku/internal/engine_bytes.h>

#if !defined(NARAKU_NO_SIMD) && (defined(__x86_64__) || defined(_M_X64))
#define SIMD_SSE2 1
#include <emmintrin.h>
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

size_t ink_find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  size_t at = from;
  // A block of the positions from `at` reads the bytes up to `at + 15 + k1`
  // and `at + 15 + k2`, those of the position `at + 15`, below `end`.
#if defined(SIMD_SSE2)
  const __m128i v1 = _mm_set1_epi8((char)b1);
  const __m128i v2 = _mm_set1_epi8((char)b2);
  while (at < end && end - at >= 16) {
    __m128i x1 = _mm_loadu_si128((const __m128i*)(const void*)(str + at + k1));
    __m128i x2 = _mm_loadu_si128((const __m128i*)(const void*)(str + at + k2));
    uint32_t mask = (uint32_t)_mm_movemask_epi8(_mm_and_si128(_mm_cmpeq_epi8(x1, v1), _mm_cmpeq_epi8(x2, v2)));
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
#elif defined(SIMD_NEON)
  const uint8x16_t v1 = vdupq_n_u8(b1);
  const uint8x16_t v2 = vdupq_n_u8(b2);
  while (at < end && end - at >= 16) {
    uint8x16_t x1 = vld1q_u8(str + at + k1);
    uint8x16_t x2 = vld1q_u8(str + at + k2);
    uint64_t mask = neon_mask(vandq_u8(vceqq_u8(x1, v1), vceqq_u8(x2, v2)));
    if (mask != 0) {
      return at + (ctz64(mask) >> 2);
    }
    at += 16;
  }
#endif
  return ink_find_pair_scalar(str, at, end, k1, b1, k2, b2);
}
