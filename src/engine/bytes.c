// The searches of bytes and of the needles for the prefilters, by SIMD where it
// is the baseline of the target. A search reads no byte past the range that the
// caller gives. The scalar versions are always compiled for the tests.

#include <naraku/internal/attributes.h>
#include <naraku/internal/engine/bytes.h>
#include <naraku/internal/engine/prefilter.h>

#include <string.h>

#if !defined(NARAKU_NO_SIMD) && (defined(__x86_64__) || defined(_M_X64))
#define SIMD_SSE2 1
#include <emmintrin.h>
#if defined(__GNUC__) || defined(__clang__)
#define SIMD_SSSE3 1
#define TARGET_SSSE3 __attribute__((target("ssse3")))
#define TARGET_AVX2 __attribute__((target("avx2")))
#include <immintrin.h>
#elif defined(_MSC_VER)
#define SIMD_SSSE3 1
#define TARGET_SSSE3
#define TARGET_AVX2
#include <immintrin.h>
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

// `x` is not 0.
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

#if defined(SIMD_SSE2)
static inline unsigned top32(uint32_t x) {
#if defined(__GNUC__) || defined(__clang__)
  return 31 - (unsigned)__builtin_clz(x);
#elif defined(_MSC_VER)
  unsigned long i;
  _BitScanReverse(&i, x);
  return (unsigned)i;
#else
  unsigned i = 31;
  while ((x >> i) == 0) {
    i--;
  }
  return i;
#endif
}
#endif

#if defined(SIMD_NEON)
static inline unsigned top64(uint64_t x) {
#if defined(__GNUC__) || defined(__clang__)
  return 63 - (unsigned)__builtin_clzll(x);
#elif defined(_MSC_VER)
  unsigned long i;
  _BitScanReverse64(&i, x);
  return (unsigned)i;
#else
  unsigned i = 63;
  while ((x >> i) == 0) {
    i--;
  }
  return i;
#endif
}

// `x` is not 0.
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

// Four bits for each byte of `eq`, the first byte in the lowest bits.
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

size_t
ink_rfind_pair_scalar(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  for (size_t at = end; at > from; at--) {
    if (str[at - 1 + k1] == b1 && str[at - 1 + k2] == b2) {
      return at - 1;
    }
  }
  return SIZE_MAX;
}

void ink_byte_set_of_table_scalar(uint8_t* set, const uint8_t* table, size_t size, uint8_t mask) {
  for (size_t i = 0; i < size; i += 8) {
    unsigned in = 0;
    for (unsigned k = 0; k < 8; k++) {
      in |= (unsigned)((table[i + k] & mask) != 0) << k;
    }
    set[i / 8] = (uint8_t)in;
  }
}

size_t ink_find_byte_in_set_scalar(const uint8_t* str, size_t len, size_t from, const uint8_t* set) {
  size_t at = from;
  while (at < len && !ink_byte_in_set(set, str[at])) {
    at++;
  }
  return at < len ? at : len;
}

size_t ink_find_byte_not_in_ascii_set_scalar(const uint8_t* str, size_t len, size_t from, const uint32_t* set) {
  size_t at = from;
  while (at < len && ink_byte_in_ascii_set(set, str[at])) {
    at++;
  }
  return at < len ? at : len;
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
static inline __m128i sse2_splat(uint8_t b) {
  return _mm_shuffle_epi32(_mm_cvtsi32_si128((int)(UINT32_C(0x01010101) * b)), 0);
}

static inline __m128i sse2_pair_block(const uint8_t* p, size_t k1, __m128i v1, size_t k2, __m128i v2) {
  __m128i x1 = _mm_loadu_si128((const __m128i*)(const void*)(p + k1));
  __m128i x2 = _mm_loadu_si128((const __m128i*)(const void*)(p + k2));
  return _mm_and_si128(_mm_cmpeq_epi8(x1, v1), _mm_cmpeq_epi8(x2, v2));
}
#elif defined(SIMD_NEON)
static inline uint8x16_t neon_pair_block(const uint8_t* p, size_t k1, uint8x16_t v1, size_t k2, uint8x16_t v2) {
  return vandq_u8(vceqq_u8(vld1q_u8(p + k1), v1), vceqq_u8(vld1q_u8(p + k2), v2));
}
#endif

static inline size_t
find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  if (from >= end) {
    return end;
  }
  if (str[from + k1] == b1 && str[from + k2] == b2) {
    return from;
  }
  size_t at = from;
  // A block reads the positions up to `at + 15`, below `end`. The first 256
  // positions go one block at a time, for a pair near `from`.
  size_t near = end - at > 256 ? at + 256 : end;
#if defined(SIMD_SSE2)
  const __m128i v1 = sse2_splat(b1);
  const __m128i v2 = sse2_splat(b2);
  while (near - at >= 16) {
    uint32_t mask = (uint32_t)_mm_movemask_epi8(sse2_pair_block(str + at, k1, v1, k2, v2));
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
  if (at == end) {
    return end;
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
  if (at < end && end - from >= 16) {
    uint32_t mask = (uint32_t)_mm_movemask_epi8(sse2_pair_block(str + end - 16, k1, v1, k2, v2));
    return mask != 0 ? end - 16 + ctz32(mask) : end;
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
  if (at == end) {
    return end;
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
  if (at < end && end - from >= 16) {
    uint64_t mask = neon_mask(neon_pair_block(str + end - 16, k1, v1, k2, v2));
    return mask != 0 ? end - 16 + (ctz64(mask) >> 2) : end;
  }
#else
  (void)near;
#endif
  return ink_find_pair_scalar(str, at, end, k1, b1, k2, b2);
}

size_t ink_find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  return find_pair(str, from, end, k1, b1, k2, b2);
}

#if defined(SIMD_SSE2)
static inline __m128i
sse2_folded_block(const uint8_t* p, size_t k1, __m128i m1, __m128i v1, size_t k2, __m128i m2, __m128i v2) {
  __m128i x1 = _mm_or_si128(_mm_loadu_si128((const __m128i*)(const void*)(p + k1)), m1);
  __m128i x2 = _mm_or_si128(_mm_loadu_si128((const __m128i*)(const void*)(p + k2)), m2);
  return _mm_and_si128(_mm_cmpeq_epi8(x1, v1), _mm_cmpeq_epi8(x2, v2));
}
#elif defined(SIMD_NEON)
static inline uint8x16_t
neon_folded_block(const uint8_t* p, size_t k1, uint8x16_t m1, uint8x16_t v1, size_t k2, uint8x16_t m2, uint8x16_t v2) {
  return vandq_u8(vceqq_u8(vorrq_u8(vld1q_u8(p + k1), m1), v1), vceqq_u8(vorrq_u8(vld1q_u8(p + k2), m2), v2));
}
#endif

// The first position `at` in `[from, end)` where `str[at + k1] | m1` is `b1`
// and `str[at + k2] | m2` is `b2`, or `end`.
static size_t find_pair_folded(
  const uint8_t* str,
  size_t from,
  size_t end,
  size_t k1,
  uint8_t b1,
  uint8_t m1,
  size_t k2,
  uint8_t b2,
  uint8_t m2
) {
  size_t at = from;
#if defined(SIMD_SSE2)
  const __m128i v1 = sse2_splat(b1);
  const __m128i v2 = sse2_splat(b2);
  const __m128i n1 = sse2_splat(m1);
  const __m128i n2 = sse2_splat(m2);
  while (end - at >= 64) {
    __m128i e0 = sse2_folded_block(str + at, k1, n1, v1, k2, n2, v2);
    __m128i e1 = sse2_folded_block(str + at + 16, k1, n1, v1, k2, n2, v2);
    __m128i e2 = sse2_folded_block(str + at + 32, k1, n1, v1, k2, n2, v2);
    __m128i e3 = sse2_folded_block(str + at + 48, k1, n1, v1, k2, n2, v2);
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
    uint32_t mask = (uint32_t)_mm_movemask_epi8(sse2_folded_block(str + at, k1, n1, v1, k2, n2, v2));
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
  if (at < end && end - from >= 16) {
    uint32_t mask = (uint32_t)_mm_movemask_epi8(sse2_folded_block(str + end - 16, k1, n1, v1, k2, n2, v2));
    return mask != 0 ? end - 16 + ctz32(mask) : end;
  }
#elif defined(SIMD_NEON)
  const uint8x16_t v1 = vdupq_n_u8(b1);
  const uint8x16_t v2 = vdupq_n_u8(b2);
  const uint8x16_t n1 = vdupq_n_u8(m1);
  const uint8x16_t n2 = vdupq_n_u8(m2);
  while (end - at >= 16) {
    uint64_t mask = neon_mask(neon_folded_block(str + at, k1, n1, v1, k2, n2, v2));
    if (mask != 0) {
      return at + (ctz64(mask) >> 2);
    }
    at += 16;
  }
  if (at < end && end - from >= 16) {
    uint64_t mask = neon_mask(neon_folded_block(str + end - 16, k1, n1, v1, k2, n2, v2));
    return mask != 0 ? end - 16 + (ctz64(mask) >> 2) : end;
  }
#endif
  while (at < end && ((str[at + k1] | m1) != b1 || (str[at + k2] | m2) != b2)) {
    at++;
  }
  return at;
}

size_t ink_rfind_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  size_t at = end;
#if defined(SIMD_SSE2)
  const __m128i v1 = _mm_set1_epi8((char)b1);
  const __m128i v2 = _mm_set1_epi8((char)b2);
  while (at > from && at - from >= 16) {
    uint32_t mask = (uint32_t)_mm_movemask_epi8(sse2_pair_block(str + at - 16, k1, v1, k2, v2));
    if (mask != 0) {
      return at - 16 + top32(mask);
    }
    at -= 16;
  }
#elif defined(SIMD_NEON)
  const uint8x16_t v1 = vdupq_n_u8(b1);
  const uint8x16_t v2 = vdupq_n_u8(b2);
  while (at > from && at - from >= 16) {
    uint64_t mask = neon_mask(neon_pair_block(str + at - 16, k1, v1, k2, v2));
    if (mask != 0) {
      return at - 16 + (top64(mask) >> 2);
    }
    at -= 16;
  }
#endif
  return ink_rfind_pair_scalar(str, from, at, k1, b1, k2, b2);
}

// ============================================================================
//
// The features of the CPU
//
// ============================================================================

#if defined(SIMD_SSSE3)
#if defined(__GNUC__) || defined(__clang__)
bool ink_has_ssse3(void) {
  return __builtin_cpu_supports("ssse3") != 0;
}

bool ink_has_avx2(void) {
  return __builtin_cpu_supports("avx2") != 0;
}
#else
enum { CPU_UNCHECKED, CPU_PRESENT, CPU_ABSENT };

// An exception to keeping no mutable global state: the CPU decides the values,
// so the threads that race to write them write the same ones.
static volatile long ssse3_state = CPU_UNCHECKED;
static volatile long avx2_state = CPU_UNCHECKED;

bool ink_has_ssse3(void) {
  long state = ssse3_state;
  if (state == CPU_UNCHECKED) {
    int info[4];
    __cpuid(info, 1);
    state = ((info[2] >> 9) & 1) != 0 ? CPU_PRESENT : CPU_ABSENT;
    _InterlockedExchange(&ssse3_state, state);
  }
  return state == CPU_PRESENT;
}

bool ink_has_avx2(void) {
  long state = avx2_state;
  if (state == CPU_UNCHECKED) {
    int info[4];
    __cpuid(info, 0);
    bool avx2 = false;
    if (info[0] >= 7) {
      __cpuid(info, 1);
      // The OS must save the upper halves of the registers.
      bool os_saves_ymm = ((info[2] >> 27) & 1) != 0 && (_xgetbv(0) & 6) == 6;
      __cpuidex(info, 7, 0);
      avx2 = os_saves_ymm && ((info[1] >> 5) & 1) != 0;
    }
    state = avx2 ? CPU_PRESENT : CPU_ABSENT;
    _InterlockedExchange(&avx2_state, state);
  }
  return state == CPU_PRESENT;
}
#endif
#endif

// ============================================================================
//
// The searches of a set
//
// ============================================================================

// The words of a set of ASCII are read as its bytes, as every target of SIMD
// here is little endian.

#if defined(SIMD_SSSE3)
typedef struct {
  __m128i low;
  __m128i high;
} ssse3_set_t;

NARAKU_INLINE TARGET_SSSE3 ssse3_set_t ssse3_set(const uint8_t* set, bool ascii) {
  ssse3_set_t s;
  s.low = _mm_loadu_si128((const __m128i*)(const void*)set);
  s.high = ascii ? _mm_setzero_si128() : _mm_loadu_si128((const __m128i*)(const void*)(set + 16));
  return s;
}

NARAKU_INLINE TARGET_SSSE3 uint32_t ssse3_set_block(const uint8_t* p, ssse3_set_t s, bool ascii, bool in) {
  const __m128i top = _mm_set1_epi8((char)0x80);
  const __m128i bits = _mm_setr_epi8(1, 2, 4, 8, 16, 32, 64, (char)0x80, 1, 2, 4, 8, 16, 32, 64, (char)0x80);
  __m128i x = _mm_loadu_si128((const __m128i*)(const void*)p);
  // A shuffle gives 0 for an index with the top bit.
  __m128i index = _mm_or_si128(_mm_and_si128(_mm_srli_epi16(x, 3), _mm_set1_epi8(0x0F)), _mm_and_si128(x, top));
  __m128i row = _mm_shuffle_epi8(s.low, index);
  if (!ascii) {
    row = _mm_or_si128(row, _mm_shuffle_epi8(s.high, _mm_xor_si128(index, top)));
  }
  __m128i bit = _mm_shuffle_epi8(bits, _mm_and_si128(x, _mm_set1_epi8(7)));
  uint32_t mask = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(_mm_and_si128(row, bit), bit));
  return in ? mask : ~mask & 0xFFFF;
}

NARAKU_INLINE TARGET_SSSE3 size_t
find_set_ssse3(const uint8_t* str, size_t len, size_t from, const uint8_t* set, bool ascii, bool in) {
  const ssse3_set_t s = ssse3_set(set, ascii);
  size_t at = from;
  while (at < len && len - at >= 16) {
    uint32_t mask = ssse3_set_block(str + at, s, ascii, in);
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 16;
  }
  if (at >= len) {
    return len;
  }
  if (len >= 16) {
    size_t block = len - 16;
    uint32_t mask = ssse3_set_block(str + block, s, ascii, in) & (UINT32_C(0xFFFF) << (at - block));
    return mask != 0 ? block + ctz32(mask) : len;
  }
  return SIZE_MAX;
}

TARGET_SSSE3 size_t ink_find_byte_in_set_ssse3(const uint8_t* str, size_t len, size_t from, const uint8_t* set) {
  size_t found = find_set_ssse3(str, len, from, set, false, true);
  return found != SIZE_MAX ? found : ink_find_byte_in_set_scalar(str, len, from, set);
}

TARGET_SSSE3 size_t
ink_find_byte_not_in_ascii_set_ssse3(const uint8_t* str, size_t len, size_t from, const uint32_t* set) {
  size_t found = find_set_ssse3(str, len, from, (const uint8_t*)(const void*)set, true, false);
  return found != SIZE_MAX ? found : ink_find_byte_not_in_ascii_set_scalar(str, len, from, set);
}

typedef struct {
  __m256i low;
  __m256i high;
} avx2_set_t;

NARAKU_INLINE TARGET_AVX2 avx2_set_t avx2_set(const uint8_t* set, bool ascii) {
  avx2_set_t s;
  s.low = _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(const void*)set));
  s.high = ascii ? _mm256_setzero_si256()
                 : _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(const void*)(set + 16)));
  return s;
}

NARAKU_INLINE TARGET_AVX2 uint32_t avx2_set_block(const uint8_t* p, avx2_set_t s, bool ascii, bool in) {
  const __m256i top = _mm256_set1_epi8((char)0x80);
  const __m256i bits =
    _mm256_broadcastsi128_si256(_mm_setr_epi8(1, 2, 4, 8, 16, 32, 64, (char)0x80, 1, 2, 4, 8, 16, 32, 64, (char)0x80));
  __m256i x = _mm256_loadu_si256((const __m256i*)(const void*)p);
  __m256i index =
    _mm256_or_si256(_mm256_and_si256(_mm256_srli_epi16(x, 3), _mm256_set1_epi8(0x0F)), _mm256_and_si256(x, top));
  __m256i row = _mm256_shuffle_epi8(s.low, index);
  if (!ascii) {
    row = _mm256_or_si256(row, _mm256_shuffle_epi8(s.high, _mm256_xor_si256(index, top)));
  }
  __m256i bit = _mm256_shuffle_epi8(bits, _mm256_and_si256(x, _mm256_set1_epi8(7)));
  uint32_t mask = (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(_mm256_and_si256(row, bit), bit));
  return in ? mask : ~mask;
}

NARAKU_INLINE TARGET_AVX2 size_t
find_set_avx2(const uint8_t* str, size_t len, size_t from, const uint8_t* set, bool ascii, bool in) {
  const avx2_set_t s = avx2_set(set, ascii);
  size_t at = from;
  while (at < len && len - at >= 32) {
    uint32_t mask = avx2_set_block(str + at, s, ascii, in);
    if (mask != 0) {
      return at + ctz32(mask);
    }
    at += 32;
  }
  if (at >= len) {
    return len;
  }
  if (len >= 32) {
    size_t block = len - 32;
    uint32_t mask = avx2_set_block(str + block, s, ascii, in) & (UINT32_MAX << (at - block));
    return mask != 0 ? block + ctz32(mask) : len;
  }
  return SIZE_MAX;
}

TARGET_AVX2 size_t ink_find_byte_in_set_avx2(const uint8_t* str, size_t len, size_t from, const uint8_t* set) {
  size_t found = find_set_avx2(str, len, from, set, false, true);
  return found != SIZE_MAX ? found : ink_find_byte_in_set_ssse3(str, len, from, set);
}

TARGET_AVX2 size_t
ink_find_byte_not_in_ascii_set_avx2(const uint8_t* str, size_t len, size_t from, const uint32_t* set) {
  size_t found = find_set_avx2(str, len, from, (const uint8_t*)(const void*)set, true, false);
  return found != SIZE_MAX ? found : ink_find_byte_not_in_ascii_set_ssse3(str, len, from, set);
}

#elif defined(SIMD_NEON)
NARAKU_INLINE uint64_t neon_set_block(const uint8_t* p, uint8x16x2_t s, bool ascii, bool in) {
  static const uint8_t BITS[16] = {1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128};
  uint8x16_t x = vld1q_u8(p);
  uint8x16_t index = vshrq_n_u8(x, 3);
  uint8x16_t row = ascii ? vqtbl1q_u8(s.val[0], index) : vqtbl2q_u8(s, index);
  uint8x16_t bit = vqtbl1q_u8(vld1q_u8(BITS), vandq_u8(x, vdupq_n_u8(7)));
  return neon_mask(in ? vtstq_u8(row, bit) : vceqzq_u8(vandq_u8(row, bit)));
}

NARAKU_INLINE uint8x16x2_t neon_set(const uint8_t* set, bool ascii) {
  uint8x16x2_t s;
  s.val[0] = vld1q_u8(set);
  s.val[1] = ascii ? vdupq_n_u8(0) : vld1q_u8(set + 16);
  return s;
}

NARAKU_INLINE size_t
find_set_neon(const uint8_t* str, size_t len, size_t from, const uint8_t* set, bool ascii, bool in) {
  const uint8x16x2_t s = neon_set(set, ascii);
  size_t at = from;
  while (at < len && len - at >= 16) {
    uint64_t mask = neon_set_block(str + at, s, ascii, in);
    if (mask != 0) {
      return at + (ctz64(mask) >> 2);
    }
    at += 16;
  }
  if (at >= len) {
    return len;
  }
  if (len >= 16) {
    size_t block = len - 16;
    uint64_t mask = neon_set_block(str + block, s, ascii, in) & (UINT64_MAX << (4 * (at - block)));
    return mask != 0 ? block + (ctz64(mask) >> 2) : len;
  }
  return SIZE_MAX;
}
#endif

void ink_byte_set_of_table(uint8_t* set, const uint8_t* table, size_t size, uint8_t mask) {
#if defined(SIMD_SSE2)
  const __m128i bits = _mm_set1_epi8((char)mask);
  const __m128i zero = _mm_setzero_si128();
  for (size_t i = 0; i < size; i += 32) {
    __m128i x = _mm_loadu_si128((const __m128i*)(const void*)(table + i));
    __m128i y = _mm_loadu_si128((const __m128i*)(const void*)(table + i + 16));
    uint32_t low = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(_mm_and_si128(x, bits), zero));
    uint32_t high = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(_mm_and_si128(y, bits), zero));
    uint32_t in = ~(low | high << 16);
    memcpy(set + i / 8, &in, sizeof(in));
  }
#elif defined(SIMD_NEON)
  static const uint8_t BITS[16] = {1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128};
  const uint8x16_t bits = vld1q_u8(BITS);
  const uint8x16_t any = vdupq_n_u8(mask);
  for (size_t i = 0; i < size; i += 64) {
    uint8x16_t a = vandq_u8(vtstq_u8(vld1q_u8(table + i), any), bits);
    uint8x16_t b = vandq_u8(vtstq_u8(vld1q_u8(table + i + 16), any), bits);
    uint8x16_t c = vandq_u8(vtstq_u8(vld1q_u8(table + i + 32), any), bits);
    uint8x16_t d = vandq_u8(vtstq_u8(vld1q_u8(table + i + 48), any), bits);
    uint8x16_t all = vpaddq_u8(vpaddq_u8(a, b), vpaddq_u8(c, d));
    vst1_u8(set + i / 8, vget_low_u8(vpaddq_u8(all, all)));
  }
#else
  ink_byte_set_of_table_scalar(set, table, size, mask);
#endif
}

size_t ink_find_byte_in_set_rest(const uint8_t* str, size_t len, size_t from, const uint8_t* set) {
#if defined(SIMD_SSSE3)
  if (ink_has_avx2()) {
    return ink_find_byte_in_set_avx2(str, len, from, set);
  }
  if (ink_has_ssse3()) {
    return ink_find_byte_in_set_ssse3(str, len, from, set);
  }
#elif defined(SIMD_NEON)
  size_t found = find_set_neon(str, len, from, set, false, true);
  if (found != SIZE_MAX) {
    return found;
  }
#endif
  return ink_find_byte_in_set_scalar(str, len, from, set);
}

size_t ink_find_byte_not_in_ascii_set_rest(const uint8_t* str, size_t len, size_t from, const uint32_t* set) {
#if defined(SIMD_SSSE3)
  if (ink_has_avx2()) {
    return ink_find_byte_not_in_ascii_set_avx2(str, len, from, set);
  }
  if (ink_has_ssse3()) {
    return ink_find_byte_not_in_ascii_set_ssse3(str, len, from, set);
  }
#elif defined(SIMD_NEON)
  size_t found = find_set_neon(str, len, from, (const uint8_t*)(const void*)set, true, false);
  if (found != SIZE_MAX) {
    return found;
  }
#endif
  return ink_find_byte_not_in_ascii_set_scalar(str, len, from, set);
}

// The adaptive search goes by `memchr` of the first byte while it is rare, and
// by the pair for doubling spans while it is common. A position that `memchr`
// finds costs `PAIR_COST` bytes read, which the bytes read before it pay for.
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

static int compare_literals(const uint8_t* lits, size_t a, size_t b) {
  size_t na = lits[a];
  size_t nb = lits[b];
  int c = memcmp(lits + a + 1, lits + b + 1, na < nb ? na : nb);
  return c != 0 ? c : (na > nb) - (na < nb);
}

static inline void teddy_buckets(ink_teddy_t* teddy, size_t n) {
  for (size_t b = 0; b <= INK_TEDDY_BUCKETS; b++) {
    teddy->begins[b] = (uint8_t)(b * n / INK_TEDDY_BUCKETS);
  }
}

void ink_teddy_init(ink_teddy_t* teddy, const uint8_t* lits, size_t len) {
  memset(teddy, 0, sizeof(*teddy));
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
  teddy->single_bytes = true;
  for (size_t i = 0; i < len; i += 1 + (size_t)lits[i]) {
    teddy->single_bytes = teddy->single_bytes && lits[i] == 1;
    teddy->bytes[lits[i + 1] >> 3] |= (uint8_t)(1U << (lits[i + 1] & 7));
  }
  for (size_t i = 0; i < n; i++) {
    teddy->offsets[i] = (uint16_t)(at[i] + 1);
    teddy->lens[i] = lits[at[i]];
  }
  teddy_buckets(teddy, n);
  for (size_t b = 0; b < INK_TEDDY_BUCKETS; b++) {
    for (size_t i = teddy->begins[b]; i < teddy->begins[b + 1]; i++) {
      const uint8_t* lit = lits + teddy->offsets[i];
      for (size_t j = 0; j < teddy->num_masks; j++) {
        teddy->lo[j][lit[j] & 15] |= (uint8_t)(1U << b);
        teddy->hi[j][lit[j] >> 4] |= (uint8_t)(1U << b);
      }
    }
  }
}

bool ink_teddy_valid_sets(const uint8_t* lits, size_t len) {
  size_t n = 0;
  for (size_t at = 0; at < len; at += 1 + 32 * (size_t)lits[at]) {
    if (lits[at] == 0 || 32 * (size_t)lits[at] > len - at - 1 || n == INK_TEDDY_MAX_LITERALS) {
      return false;
    }
    n++;
  }
  return n >= 1 && len <= UINT16_MAX;
}

void ink_teddy_init_sets(ink_teddy_t* teddy, const uint8_t* lits, size_t len) {
  memset(teddy, 0, sizeof(*teddy));
  teddy->sets = true;
  size_t n = 0;
  size_t shortest = SIZE_MAX;
  teddy->single_bytes = true;
  for (size_t i = 0; i < len; i += 1 + 32 * (size_t)lits[i]) {
    teddy->offsets[n] = (uint16_t)(i + 1);
    teddy->lens[n] = lits[i];
    n++;
    shortest = lits[i] < shortest ? lits[i] : shortest;
    teddy->single_bytes = teddy->single_bytes && lits[i] == 1;
    for (size_t k = 0; k < 32; k++) {
      teddy->bytes[k] |= lits[i + 1 + k];
    }
  }
  teddy->num_masks = (uint32_t)(shortest < INK_TEDDY_MAX_MASKS ? shortest : INK_TEDDY_MAX_MASKS);
  teddy_buckets(teddy, n);
  for (size_t b = 0; b < INK_TEDDY_BUCKETS; b++) {
    for (size_t i = teddy->begins[b]; i < teddy->begins[b + 1]; i++) {
      const uint8_t* sets = lits + teddy->offsets[i];
      for (size_t j = 0; j < teddy->num_masks; j++) {
        for (size_t c = 0; c < 256; c++) {
          if (((sets[32 * j + (c >> 3)] >> (c & 7)) & 1) != 0) {
            teddy->lo[j][c & 15] |= (uint8_t)(1U << b);
            teddy->hi[j][c >> 4] |= (uint8_t)(1U << b);
          }
        }
      }
    }
  }
}

static inline bool sets_at(const uint8_t* sets, size_t n, const uint8_t* p) {
  while (n >= 4) {
    if (
      !ink_byte_in_set(sets, p[0]) || !ink_byte_in_set(sets + 32, p[1]) || !ink_byte_in_set(sets + 64, p[2]) ||
      !ink_byte_in_set(sets + 96, p[3])
    ) {
      return false;
    }
    sets += 128;
    p += 4;
    n -= 4;
  }
  if (n >= 2) {
    if (!ink_byte_in_set(sets, p[0]) || !ink_byte_in_set(sets + 32, p[1])) {
      return false;
    }
    sets += 64;
    p += 2;
    n -= 2;
  }
  return n == 0 || ink_byte_in_set(sets, *p);
}

static inline bool teddy_literal_at(const uint8_t* lit, size_t n, const uint8_t* p) {
  size_t k = 0;
  while (k < n && p[k] == lit[k]) {
    k++;
  }
  return k == n;
}

NARAKU_INLINE bool teddy_verify_by(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t at,
  uint32_t bits,
  bool sets
) {
  while (bits != 0) {
    unsigned b = ctz32(bits);
    bits &= bits - 1;
    for (size_t i = teddy->begins[b]; i < teddy->begins[b + 1]; i++) {
      size_t n = teddy->lens[i];
      const uint8_t* lit = lits + teddy->offsets[i];
      if (n > len - at) {
        continue;
      }
      if (sets ? sets_at(lit, n, str + at) : teddy_literal_at(lit, n, str + at)) {
        return true;
      }
    }
  }
  return false;
}

static inline bool
teddy_verify(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t at, uint32_t bits) {
  if (teddy->single_bytes) {
    return ink_byte_in_set(teddy->bytes, str[at]);
  }
  if (teddy->sets) {
    return teddy_verify_by(teddy, lits, str, len, at, bits, true);
  }
  return teddy_verify_by(teddy, lits, str, len, at, bits, false);
}

#if INK_TEDDY_MAX_MASKS != 3
#error "the searches have a case for each number of masks"
#endif

// `m` is `teddy->num_masks`.
NARAKU_INLINE size_t teddy_find_scalar_by(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t until,
  size_t m
) {
  // A literal has at least `m` bytes.
  for (size_t at = from; at < until; at++) {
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

// Tries the positions from `from` up to `until`.
static size_t teddy_find_scalar_until(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t until
) {
  // Stop where fewer than m bytes remain for the masks.
  size_t m = teddy->num_masks;
  if (len < m) {
    return SIZE_MAX;
  }
  if (until > len - m + 1) {
    until = len - m + 1;
  }
  switch (teddy->num_masks) {
    case 1:
      return teddy_find_scalar_by(teddy, lits, str, len, from, until, 1);
    case 2:
      return teddy_find_scalar_by(teddy, lits, str, len, from, until, 2);
    default:
      return teddy_find_scalar_by(teddy, lits, str, len, from, until, 3);
  }
}

size_t
ink_teddy_find_scalar(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  if (teddy->single_bytes) {
    for (size_t at = from; at < len; at++) {
      if (ink_byte_in_set(teddy->bytes, str[at])) {
        return at;
      }
    }
    return SIZE_MAX;
  }
  return teddy_find_scalar_until(teddy, lits, str, len, from, len);
}

size_t ink_teddy_rfind_scalar(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
) {
  size_t m = teddy->num_masks;
  if (len < m || from > len - m) {
    return SIZE_MAX;
  }
  size_t at = upto < len - m ? upto : len - m;
  for (; at >= from; at--) {
    uint32_t bits = 0xFF;
    for (size_t j = 0; j < m; j++) {
      uint8_t c = str[at + j];
      bits &= (uint32_t)(teddy->lo[j][c & 15] & teddy->hi[j][c >> 4]);
    }
    if (bits != 0 && teddy_verify(teddy, lits, str, len, at, bits)) {
      return at;
    }
    if (at == 0) {
      break;
    }
  }
  return SIZE_MAX;
}

// A block of `w` lanes reads the bytes up to `at + w - 1 + m - 1`. Its lanes are
// verified from the first, so that the first literal found is the first in the
// string.

#if defined(SIMD_SSSE3)
// Check 8 to 16 starting positions. A partial block always starts at zero.
NARAKU_INLINE TARGET_SSSE3 size_t teddy_ssse3_block(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t m,
  size_t block,
  size_t count
) {
  __m128i lo[INK_TEDDY_MAX_MASKS];
  __m128i hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = _mm_loadu_si128((const __m128i*)(const void*)teddy->lo[j]);
    hi[j] = _mm_loadu_si128((const __m128i*)(const void*)teddy->hi[j]);
  }
  const __m128i nibble = _mm_set1_epi8(0x0F);
  const __m128i zero = _mm_setzero_si128();
  const __m128i indices = _mm_setr_epi8(0, 1, 2, 3, 4, 5, 6, 7, 0, 0, 0, 0, 0, 0, 0, 0);
  __m128i shift = _mm_add_epi8(indices, _mm_set1_epi8((char)(16 - count)));
  __m128i res = _mm_set1_epi8((char)0xFF);
  for (size_t j = 0; j < m; j++) {
    __m128i x;
    if (count < 16) {
      // Load the first and last eight positions and shuffle the overlap
      // out of the upper half. The mask below discards unused lanes.
      __m128i first = _mm_loadl_epi64((const __m128i*)(const void*)(str + j));
      __m128i tail = _mm_loadl_epi64((const __m128i*)(const void*)(str + count - 8 + j));
      x = _mm_unpacklo_epi64(first, _mm_shuffle_epi8(tail, shift));
    } else {
      x = _mm_loadu_si128((const __m128i*)(const void*)(str + block + j));
    }
    __m128i l = _mm_shuffle_epi8(lo[j], _mm_and_si128(x, nibble));
    __m128i h = _mm_shuffle_epi8(hi[j], _mm_and_si128(_mm_srli_epi16(x, 4), nibble));
    res = _mm_and_si128(res, _mm_and_si128(l, h));
  }
  uint32_t mask = ~(uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(res, zero)) & ((UINT32_C(1) << count) - 1) &
                  (UINT32_C(0xFFFF) << (from - block));
  if (mask != 0) {
    uint8_t lanes[16];
    _mm_storeu_si128((__m128i*)(void*)lanes, res);
    while (mask != 0) {
      unsigned i = ctz32(mask);
      mask &= mask - 1;
      if (teddy_verify(teddy, lits, str, len, block + i, lanes[i])) {
        return block + i;
      }
    }
  }
  return SIZE_MAX;
}

// `m` is `teddy->num_masks`.
NARAKU_INLINE TARGET_SSSE3 size_t teddy_find_ssse3_by(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t m
) {
  if (len < 7 + m) {
    return ink_teddy_find_scalar(teddy, lits, str, len, from);
  }
  if (from > len - m) {
    return SIZE_MAX;
  }
  size_t count = len - m + 1;
  if (count < 16) {
    return teddy_ssse3_block(teddy, lits, str, len, from, m, 0, count);
  }
  size_t last = count - 16;
  while (from < last) {
    size_t found = teddy_ssse3_block(teddy, lits, str, len, from, m, from, 16);
    if (found != SIZE_MAX) {
      return found;
    }
    from += 16;
  }
  return teddy_ssse3_block(teddy, lits, str, len, from, m, last, 16);
}

TARGET_SSSE3 size_t
ink_teddy_find_ssse3(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  switch (teddy->num_masks) {
    case 1:
      return teddy_find_ssse3_by(teddy, lits, str, len, from, 1);
    case 2:
      return teddy_find_ssse3_by(teddy, lits, str, len, from, 2);
    default:
      return teddy_find_ssse3_by(teddy, lits, str, len, from, 3);
  }
}

TARGET_SSSE3 size_t ink_teddy_rfind_ssse3(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
) {
  size_t m = teddy->num_masks;
  if (len < m || from > len - m || upto < from) {
    return SIZE_MAX;
  }
  __m128i lo[INK_TEDDY_MAX_MASKS];
  __m128i hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = _mm_loadu_si128((const __m128i*)(const void*)teddy->lo[j]);
    hi[j] = _mm_loadu_si128((const __m128i*)(const void*)teddy->hi[j]);
  }
  const __m128i nibble = _mm_set1_epi8(0x0F);
  const __m128i zero = _mm_setzero_si128();
  size_t end = (upto < len - m ? upto : len - m) + 1;
  while (end - from >= 16) {
    size_t at = end - 16;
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
        unsigned i = top32(mask);
        mask &= ~(UINT32_C(1) << i);
        if (teddy_verify(teddy, lits, str, len, at + i, lanes[i])) {
          return at + i;
        }
      }
    }
    end = at;
  }
  return end > from ? ink_teddy_rfind_scalar(teddy, lits, str, len, from, end - 1) : SIZE_MAX;
}

// `m` is `teddy->num_masks`.
NARAKU_INLINE TARGET_AVX2 size_t teddy_find_avx2_by(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t m
) {
  if (from >= len || len - from < 31 + m) {
    return teddy_find_ssse3_by(teddy, lits, str, len, from, m);
  }
  __m256i lo[INK_TEDDY_MAX_MASKS];
  __m256i hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(const void*)teddy->lo[j]));
    hi[j] = _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(const void*)teddy->hi[j]));
  }
  const __m256i nibble = _mm256_set1_epi8(0x0F);
  // A single needle uses only bit 7. Put the second mask in bit 6
  // so the same two shuffles classify both bytes of each pair.
  if (m == 2 && teddy->sets && teddy->begins[INK_TEDDY_BUCKETS] == 1) {
    __m256i pair_lo = _mm256_or_si256(lo[0], _mm256_srli_epi16(lo[1], 1));
    __m256i pair_hi = _mm256_or_si256(hi[0], _mm256_srli_epi16(hi[1], 1));
    const uint8_t* sets = lits + teddy->offsets[0];
    size_t at = from;
    do {
      __m256i x = _mm256_loadu_si256((const __m256i*)(const void*)(str + at));
      __m256i l = _mm256_shuffle_epi8(pair_lo, _mm256_and_si256(x, nibble));
      __m256i h = _mm256_shuffle_epi8(pair_hi, _mm256_and_si256(_mm256_srli_epi16(x, 4), nibble));
      __m256i bits = _mm256_and_si256(l, h);
      uint32_t first = (uint32_t)_mm256_movemask_epi8(bits);
      uint32_t second = (uint32_t)_mm256_movemask_epi8(_mm256_add_epi8(bits, bits));
      uint32_t mask = first & (second >> 1);
      while (mask != 0) {
        unsigned i = ctz32(mask);
        mask &= mask - 1;
        if (sets_at(sets, 2, str + at + i)) {
          return at + i;
        }
      }
      // The last byte can start the next pair.
      at += 31;
    } while (at <= len - 32);
    return teddy_find_ssse3_by(teddy, lits, str, len, at, m);
  }
  const __m256i zero = _mm256_setzero_si256();
  size_t at = from;
  while (at < len && len - at >= 31 + m) {
    __m256i res = _mm256_set1_epi8((char)0xFF);
    for (size_t j = 0; j < m; j++) {
      __m256i x = _mm256_loadu_si256((const __m256i*)(const void*)(str + at + j));
      __m256i l = _mm256_shuffle_epi8(lo[j], _mm256_and_si256(x, nibble));
      __m256i h = _mm256_shuffle_epi8(hi[j], _mm256_and_si256(_mm256_srli_epi16(x, 4), nibble));
      res = _mm256_and_si256(res, _mm256_and_si256(l, h));
    }
    uint32_t mask = ~(uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(res, zero));
    if (mask != 0) {
      uint8_t lanes[32];
      _mm256_storeu_si256((__m256i*)(void*)lanes, res);
      while (mask != 0) {
        unsigned i = ctz32(mask);
        mask &= mask - 1;
        if (teddy_verify(teddy, lits, str, len, at + i, lanes[i])) {
          return at + i;
        }
      }
    }
    at += 32;
  }
  return teddy_find_ssse3_by(teddy, lits, str, len, at, m);
}

TARGET_AVX2 size_t
ink_teddy_find_avx2(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  switch (teddy->num_masks) {
    case 1:
      return teddy_find_avx2_by(teddy, lits, str, len, from, 1);
    case 2:
      return teddy_find_avx2_by(teddy, lits, str, len, from, 2);
    default:
      return teddy_find_avx2_by(teddy, lits, str, len, from, 3);
  }
}

TARGET_AVX2 size_t ink_teddy_rfind_avx2(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
) {
  size_t m = teddy->num_masks;
  if (len < m || from > len - m || upto < from) {
    return SIZE_MAX;
  }
  size_t end = (upto < len - m ? upto : len - m) + 1;
  if (end - from < 32) {
    return ink_teddy_rfind_ssse3(teddy, lits, str, len, from, upto);
  }
  __m256i lo[INK_TEDDY_MAX_MASKS];
  __m256i hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(const void*)teddy->lo[j]));
    hi[j] = _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(const void*)teddy->hi[j]));
  }
  const __m256i nibble = _mm256_set1_epi8(0x0F);
  const __m256i zero = _mm256_setzero_si256();
  while (end - from >= 32) {
    size_t at = end - 32;
    __m256i res = _mm256_set1_epi8((char)0xFF);
    for (size_t j = 0; j < m; j++) {
      __m256i x = _mm256_loadu_si256((const __m256i*)(const void*)(str + at + j));
      __m256i l = _mm256_shuffle_epi8(lo[j], _mm256_and_si256(x, nibble));
      __m256i h = _mm256_shuffle_epi8(hi[j], _mm256_and_si256(_mm256_srli_epi16(x, 4), nibble));
      res = _mm256_and_si256(res, _mm256_and_si256(l, h));
    }
    uint32_t mask = ~(uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(res, zero));
    if (mask != 0) {
      uint8_t lanes[32];
      _mm256_storeu_si256((__m256i*)(void*)lanes, res);
      while (mask != 0) {
        unsigned i = top32(mask);
        mask &= ~(UINT32_C(1) << i);
        if (teddy_verify(teddy, lits, str, len, at + i, lanes[i])) {
          return at + i;
        }
      }
    }
    end = at;
  }
  return end > from ? ink_teddy_rfind_ssse3(teddy, lits, str, len, from, end - 1) : SIZE_MAX;
}
#endif

#if defined(SIMD_NEON)
// `m` is `teddy->num_masks`.
NARAKU_INLINE size_t teddy_find_neon_by(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t m
) {
  if (from >= len || len - from < m) {
    return SIZE_MAX;
  }
  const uint8x16_t nibble = vdupq_n_u8(0x0F);
  uint8x16_t lo[INK_TEDDY_MAX_MASKS];
  uint8x16_t hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = vld1q_u8(teddy->lo[j]);
    hi[j] = vld1q_u8(teddy->hi[j]);
  }
  // As in the AVX2 scan, bits 7 and 6 test the first and second sets.
  if (m == 2 && len - from >= 16 && teddy->sets && teddy->begins[INK_TEDDY_BUCKETS] == 1) {
    const uint8x16_t pair_lo = vorrq_u8(lo[0], vshrq_n_u8(lo[1], 1));
    const uint8x16_t pair_hi = vorrq_u8(hi[0], vshrq_n_u8(hi[1], 1));
    const uint8_t* sets = lits + teddy->offsets[0];
    for (size_t at = from;; at += 15) {
      uint8x16_t x = vld1q_u8(str + at);
      uint8x16_t l = vqtbl1q_u8(pair_lo, vandq_u8(x, nibble));
      uint8x16_t h = vqtbl1q_u8(pair_hi, vshrq_n_u8(x, 4));
      uint8x16_t bits = vandq_u8(l, h);
      uint8x16_t next = vextq_u8(bits, vdupq_n_u8(0), 1);
      uint8x16_t hit = vandq_u8(bits, vshlq_n_u8(next, 1));
      uint64_t mask = neon_mask(vtstq_u8(hit, hit));
      while (mask != 0) {
        unsigned i = ctz64(mask) >> 2;
        mask &= ~(UINT64_C(0xF) << (4 * i));
        if (sets_at(sets, 2, str + at + i)) {
          return at + i;
        }
      }
      // The last lane has no successor. Start the next scan there.
      if (len - at < 31) {
        return teddy_find_scalar_until(teddy, lits, str, len, at + 15, len);
      }
    }
  }
  uint8_t copy[16 + INK_TEDDY_MAX_MASKS - 1];
  const uint8_t* bytes = str;
  size_t last = 0;
  uint64_t lanes_in = UINT64_MAX;
  if (len < 15 + m) {
    memset(copy, 0, sizeof(copy));
    memcpy(copy, str, len);
    bytes = copy;
    lanes_in = (UINT64_C(1) << (4 * (len - m + 1))) - 1;
  } else {
    last = len - 15 - m;
  }
  size_t at = from;
  for (;;) {
    size_t block = at < last ? at : last;
    uint8x16_t res = vdupq_n_u8(0xFF);
    for (size_t j = 0; j < m; j++) {
      uint8x16_t x = vld1q_u8(bytes + block + j);
      uint8x16_t l = vqtbl1q_u8(lo[j], vandq_u8(x, nibble));
      uint8x16_t h = vqtbl1q_u8(hi[j], vshrq_n_u8(x, 4));
      res = vandq_u8(res, vandq_u8(l, h));
    }
    uint64_t mask = neon_mask(vtstq_u8(res, res)) & lanes_in & (UINT64_MAX << (4 * (at - block)));
    if (mask != 0) {
      uint8_t lanes[16];
      vst1q_u8(lanes, res);
      while (mask != 0) {
        unsigned i = ctz64(mask) >> 2;
        mask &= ~(UINT64_C(0xF) << (4 * i));
        // ink_teddy_find has already handled single-byte alternatives.
        if (teddy_verify_by(teddy, lits, str, len, block + i, lanes[i], teddy->sets)) {
          return block + i;
        }
      }
    }
    if (block == last) {
      return SIZE_MAX;
    }
    at = block + 16;
  }
}

static size_t
teddy_find_neon(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  switch (teddy->num_masks) {
    case 1:
      return teddy_find_neon_by(teddy, lits, str, len, from, 1);
    case 2:
      return teddy_find_neon_by(teddy, lits, str, len, from, 2);
    default:
      return teddy_find_neon_by(teddy, lits, str, len, from, 3);
  }
}

static size_t teddy_rfind_neon(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
) {
  size_t m = teddy->num_masks;
  if (len < m || from > len - m || upto < from) {
    return SIZE_MAX;
  }
  uint8x16_t lo[INK_TEDDY_MAX_MASKS];
  uint8x16_t hi[INK_TEDDY_MAX_MASKS];
  for (size_t j = 0; j < m; j++) {
    lo[j] = vld1q_u8(teddy->lo[j]);
    hi[j] = vld1q_u8(teddy->hi[j]);
  }
  const uint8x16_t nibble = vdupq_n_u8(0x0F);
  size_t end = (upto < len - m ? upto : len - m) + 1;
  while (end - from >= 16) {
    size_t at = end - 16;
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
        unsigned i = top64(mask) >> 2;
        mask &= ~(UINT64_C(0xF) << (4 * i));
        if (teddy_verify(teddy, lits, str, len, at + i, lanes[i])) {
          return at + i;
        }
      }
    }
    end = at;
  }
  return end > from ? ink_teddy_rfind_scalar(teddy, lits, str, len, from, end - 1) : SIZE_MAX;
}
#endif

// The positions tried one by one before the vectors, which take longer to
// begin than a literal near `from` takes to be found.
#define TEDDY_PROBE 8

size_t ink_teddy_find(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from) {
  if (teddy->single_bytes) {
    size_t found = ink_find_byte_in_set(str, len, from, teddy->bytes);
    return found < len ? found : SIZE_MAX;
  }
#if defined(SIMD_SSSE3) || defined(SIMD_NEON)
  size_t m = teddy->num_masks;
  if (from >= len || len - from < TEDDY_PROBE + m) {
    return ink_teddy_find_scalar(teddy, lits, str, len, from);
  }
  if (len - from >= TEDDY_PROBE + 31 + m) {
    size_t found = teddy_find_scalar_until(teddy, lits, str, len, from, from + TEDDY_PROBE);
    if (found != SIZE_MAX) {
      return found;
    }
    from += TEDDY_PROBE;
  }
#endif
#if defined(SIMD_SSSE3)
  if (ink_has_avx2() && len - from >= 31 + m) {
    return ink_teddy_find_avx2(teddy, lits, str, len, from);
  }
  if (ink_has_ssse3()) {
    return ink_teddy_find_ssse3(teddy, lits, str, len, from);
  }
  return ink_teddy_find_scalar(teddy, lits, str, len, from);
#elif defined(SIMD_NEON)
  return teddy_find_neon(teddy, lits, str, len, from);
#else
  return ink_teddy_find_scalar(teddy, lits, str, len, from);
#endif
}

size_t ink_teddy_rfind(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
) {
#if defined(SIMD_SSSE3)
  if (ink_has_avx2()) {
    return ink_teddy_rfind_avx2(teddy, lits, str, len, from, upto);
  }
  if (ink_has_ssse3()) {
    return ink_teddy_rfind_ssse3(teddy, lits, str, len, from, upto);
  }
  return ink_teddy_rfind_scalar(teddy, lits, str, len, from, upto);
#elif defined(SIMD_NEON)
  return teddy_rfind_neon(teddy, lits, str, len, from, upto);
#else
  return ink_teddy_rfind_scalar(teddy, lits, str, len, from, upto);
#endif
}

// ============================================================================
//
// The needles of the prefilters
//
// ============================================================================

// The search of pairs reads fewer positions than a block one by one, which
// costs more than `memchr` of the first byte.
#define PAIR_MIN_POSITIONS 16

static inline bool needle_at(const uint8_t* str, size_t at, const uint8_t* s_bytes, size_t n, bool sets) {
  return sets ? sets_at(s_bytes, n, str + at) : memcmp(str + at, s_bytes, n) == 0;
}

static INK_NOINLINE size_t needle_find_pair_long(
  ink_prefilter_cursor_t* cur,
  const uint8_t* str,
  size_t end,
  size_t at,
  const uint8_t* s_bytes,
  size_t n,
  bool sets,
  size_t k1,
  uint8_t b1,
  size_t k2,
  uint8_t b2
) {
  ink_pair_scan_t scan = ink_pair_scan_begin(at);
  while (at < end) {
    size_t piece = ink_scan_end(cur, at, end);
    size_t next;
    if (k1 == k2) {
      const uint8_t* found = memchr(str + at + k1, b1, piece - at);
      next = found == NULL ? piece : (size_t)(found - str) - k1;
    } else {
      next = ink_find_pair_adaptive(&scan, str, at, piece, k1, b1, k2, b2);
    }
    bool candidate = next < piece;
    if (!ink_scan_count(cur, at, next + candidate)) {
      return SIZE_MAX;
    }
    if (candidate && needle_at(str, next, s_bytes, n, sets)) {
      return next;
    }
    at = next + candidate;
  }
  return SIZE_MAX;
}

#if defined(SIMD_SSE2) || defined(SIMD_NEON)
NARAKU_INLINE size_t needle_scan_pair_tail(
  const uint8_t* str,
  size_t at,
  size_t end,
  const uint8_t* s_bytes,
  size_t n,
  bool sets,
  size_t k1,
  uint8_t b1,
  size_t k2,
  uint8_t b2
) {
  // Pair scans start with at least 16 positions. Reuse the last full block
  // and discard positions through the rejected candidate.
  size_t block = end - 16;
#if defined(SIMD_SSE2)
  __m128i eq = sse2_pair_block(str + block, k1, sse2_splat(b1), k2, sse2_splat(b2));
  uint32_t mask = (uint32_t)_mm_movemask_epi8(eq) >> (at - block);
#else
  uint8x16_t eq = neon_pair_block(str + block, k1, vdupq_n_u8(b1), k2, vdupq_n_u8(b2));
  // Keep one bit per matching byte so each iteration clears one candidate.
  uint64_t mask = (neon_mask(eq) >> (4 * (at - block))) & UINT64_C(0x1111111111111111);
#endif
  while (mask != 0) {
#if defined(SIMD_SSE2)
    size_t candidate = at + ctz32(mask);
#else
    size_t candidate = at + (ctz64(mask) >> 2);
#endif
    if (needle_at(str, candidate, s_bytes, n, sets)) {
      return candidate;
    }
    mask &= mask - 1;
  }
  return end;
}
#endif

NARAKU_INLINE size_t needle_scan(
  const uint8_t* str,
  size_t at,
  size_t end,
  const uint8_t* s_bytes,
  size_t n,
  bool sets,
  size_t k1,
  uint8_t b1,
  size_t k2,
  uint8_t b2,
  bool pair
) {
  while (at < end) {
    if (pair) {
      at = find_pair(str, at, end, k1, b1, k2, b2);
    } else if (str[at + k1] != b1) {
      const uint8_t* found = memchr(str + at + k1 + 1, b1, end - at - 1);
      at = found == NULL ? end : (size_t)(found - str) - k1;
    }
    if (at == end) {
      return end;
    }
    // Consecutive candidates need no further memchr.
    do {
      if (needle_at(str, at, s_bytes, n, sets)) {
        return at;
      }
      at++;
    } while (!pair && at < end && str[at + k1] == b1);
#if defined(SIMD_SSE2) || defined(SIMD_NEON)
    if (pair && end - at < PAIR_MIN_POSITIONS) {
      return at == end ? end : needle_scan_pair_tail(str, at, end, s_bytes, n, sets, k1, b1, k2, b2);
    }
#endif
  }
  return end;
}

NARAKU_INLINE size_t needle_find_pair(
  ink_prefilter_cursor_t* cur,
  const uint8_t* str,
  size_t len,
  size_t at,
  const uint8_t* s_bytes,
  size_t n,
  bool sets,
  size_t k1,
  uint8_t b1,
  size_t k2,
  uint8_t b2
) {
  if (at > len || len - at < n) {
    return SIZE_MAX;
  }
  size_t end = len - n + 1;
  if (end - at >= cur->scan_left || (k1 != k2 && end - at > INK_PAIR_START_SPAN)) {
    return needle_find_pair_long(cur, str, end, at, s_bytes, n, sets, k1, b1, k2, b2);
  }
  bool pair = k1 != k2 && end - at >= PAIR_MIN_POSITIONS;
  size_t found = pair ? needle_scan(str, at, end, s_bytes, n, sets, k1, b1, k2, b2, true)
                      : needle_scan(str, at, end, s_bytes, n, sets, k1, b1, k2, b2, false);
  cur->scan_left -= found + (found < end) - at;
  return found < end ? found : SIZE_MAX;
}

static INK_NOINLINE size_t needle_find_folded(
  ink_prefilter_cursor_t* cur,
  const uint8_t* str,
  size_t len,
  size_t at,
  const uint8_t* sets,
  size_t n,
  size_t k1,
  uint8_t b1,
  uint8_t m1,
  size_t k2,
  uint8_t b2,
  uint8_t m2
) {
  if (at > len || len - at < n) {
    return SIZE_MAX;
  }
  size_t end = len - n + 1;
  while (at < end) {
    size_t piece = ink_scan_end(cur, at, end);
    size_t next = k1 == k2 ? ink_find_byte2(str + k1, piece, at, b1, (uint8_t)(b1 ^ m1))
                           : find_pair_folded(str, at, piece, k1, b1, m1, k2, b2, m2);
    bool candidate = next < piece;
    if (!ink_scan_count(cur, at, next + candidate)) {
      return SIZE_MAX;
    }
    if (candidate && sets_at(sets, n, str + next)) {
      return next;
    }
    at = next + candidate;
  }
  return SIZE_MAX;
}

size_t ink_table_skip_far(
  const ink_program_body_t* prog,
  ink_prefilter_cursor_t* cur,
  const uint8_t* str,
  size_t len,
  size_t at
) {
  if (at >= len) {
    return at;
  }
  const uint8_t* bytes = prog->prefilter_bytes;
  if (prog->prefilter_num_bytes == 0) {
    return len;
  }
  for (;;) {
    size_t end = ink_scan_end(cur, at, len);
    size_t found;
    switch (prog->prefilter_num_bytes) {
      case 1:
      {
        const uint8_t* p = memchr(str + at, bytes[0], end - at);
        found = p == NULL ? end : (size_t)(p - str);
        break;
      }
      case 2:
        found = ink_find_byte2(str, end, at, bytes[0], bytes[1]);
        break;
      case 3:
        found = ink_find_byte3(str, end, at, bytes[0], bytes[1], bytes[2]);
        break;
      default:
        found = ink_find_byte_in_table(str, end, at, prog->prefilter_table, prog->prefilter_set);
        break;
    }
    if (!ink_scan_count(cur, at, found)) {
      return SIZE_MAX;
    }
    if (found < end || end == len) {
      return found;
    }
    at = end;
  }
}

// One byte, or up to three byte literals separated by their length prefixes.
NARAKU_INLINE size_t needle_find_bytes(
  ink_prefilter_cursor_t* cur,
  const uint8_t* str,
  size_t len,
  size_t at,
  const uint8_t* bytes,
  size_t count
) {
  while (at < len) {
    size_t piece = ink_scan_end(cur, at, len);
    size_t found;
    switch (count) {
      case 1:
      {
        const uint8_t* p = memchr(str + at, bytes[0], piece - at);
        found = p == NULL ? piece : (size_t)(p - str);
        break;
      }
      case 2:
        found = ink_find_byte2(str, piece, at, bytes[0], bytes[2]);
        break;
      default:
        found = ink_find_byte3(str, piece, at, bytes[0], bytes[2], bytes[4]);
        break;
    }
    bool hit = found < piece;
    if (!ink_scan_count(cur, at, found + hit)) {
      return SIZE_MAX;
    }
    if (hit) {
      return found;
    }
    at = piece;
  }
  return SIZE_MAX;
}

size_t ink_needle_find(
  const ink_program_body_t* prog,
  ink_prefilter_cursor_t* cur,
  const uint8_t* str,
  size_t len,
  size_t from
) {
  const ink_prefilter_t* pf = &prog->prefilter;
  const ink_str_t* s = &prog->strs[pf->str];
  const uint8_t* s_bytes = ink_str_bytes(prog, pf->str);
  size_t at = from;
  if (pf->kind == INK_PREFILTER_LITERAL) {
    if (s->len == 1) {
      return needle_find_bytes(cur, str, len, at, s_bytes, 1);
    }
    size_t k1 = pf->offset;
    size_t k2 = pf->offset2;
    return needle_find_pair(cur, str, len, at, s_bytes, s->len, false, k1, s_bytes[k1], k2, s_bytes[k2]);
  }
  if (pf->kind == INK_PREFILTER_LITERALS) {
    if (prog->prefilter_num_literal_bytes != 0) {
      return needle_find_bytes(cur, str, len, at, s_bytes + 1, prog->prefilter_num_literal_bytes);
    }
    // A piece is searched with the bytes of the longest literal after it, so
    // that a literal that begins in it is found whole.
    while (at < len) {
      size_t piece = ink_scan_end(cur, at, len);
      size_t window = len - piece > UINT8_MAX ? piece + UINT8_MAX : len;
      size_t found = ink_teddy_find(prog->prefilter_needle.teddy, s_bytes, str, window, at);
      if (found < piece) {
        return ink_scan_count(cur, at, found + 1) ? found : SIZE_MAX;
      }
      if (!ink_scan_count(cur, at, piece)) {
        return SIZE_MAX;
      }
      at = piece;
    }
    return SIZE_MAX;
  }
  // INK_PREFILTER_SETS
  size_t n = s->len / 32;
  const uint8_t* sets = s_bytes;
  if (pf->offset < n && (prog->prefilter_pair_mask[0] | prog->prefilter_pair_mask[1]) != 0) {
    return needle_find_folded(
      cur,
      str,
      len,
      at,
      sets,
      n,
      pf->offset,
      prog->prefilter_pair[0],
      prog->prefilter_pair_mask[0],
      pf->offset2,
      prog->prefilter_pair[1],
      prog->prefilter_pair_mask[1]
    );
  }
  if (pf->offset < n) {
    return needle_find_pair(
      cur,
      str,
      len,
      at,
      sets,
      n,
      true,
      pf->offset,
      prog->prefilter_pair[0],
      pf->offset2,
      prog->prefilter_pair[1]
    );
  }
  size_t counted = at;
  while (at <= len && len - at >= n) {
    if (at - counted >= cur->scan_left) {
      if (!ink_scan_count(cur, counted, at)) {
        return SIZE_MAX;
      }
      counted = at;
    }
    if (sets_at(sets, n, str + at)) {
      return ink_scan_count(cur, counted, at) ? at : SIZE_MAX;
    }
    if (len - at == n) {
      break;
    }
    at += prog->prefilter_needle.shift[str[at + n]];
  }
  (void)ink_scan_count(cur, counted, at);
  return SIZE_MAX;
}
