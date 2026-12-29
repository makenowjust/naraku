#ifndef NARAKU_INTERNAL_ENGINE_BYTES_H
#define NARAKU_INTERNAL_ENGINE_BYTES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

size_t ink_find_byte2(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2);

size_t ink_find_byte3(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3);

/** The caller makes sure that the bytes at `i + k1` and `i + k2` are in the string for each `i`. */
size_t ink_find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);

size_t ink_rfind_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);

size_t ink_find_byte2_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2);
size_t ink_find_byte3_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3);
size_t ink_find_pair_scalar(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);
size_t ink_rfind_pair_scalar(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);

/** A bitmap of the 256 bytes, in 32 bytes. */
static inline bool ink_byte_in_set(const uint8_t* set, uint8_t b) {
  return ((set[b >> 3] >> (b & 7)) & 1) != 0;
}

/** A bitmap of the 128 bytes of ASCII, in 4 words; no other byte is in it. */
static inline bool ink_byte_in_ascii_set(const uint32_t* set, uint8_t b) {
  return b < 0x80 && ((set[b >> 5] >> (b & 31)) & 1) != 0;
}

/** A shorter string is read one byte at a time, without a call. */
#define INK_BYTE_SET_SCAN_MIN 32

#define INK_BYTE_SET_PROBE 8

size_t ink_find_byte_in_set_rest(const uint8_t* str, size_t len, size_t from, const uint8_t* set);
size_t ink_find_byte_not_in_ascii_set_rest(const uint8_t* str, size_t len, size_t from, const uint32_t* set);

static inline size_t ink_find_byte_in_set(const uint8_t* str, size_t len, size_t from, const uint8_t* set) {
  if (from >= len) {
    return len;
  }
  size_t near = len - from >= INK_BYTE_SET_SCAN_MIN ? from + INK_BYTE_SET_PROBE : len;
  for (size_t at = from; at < near; at++) {
    if (ink_byte_in_set(set, str[at])) {
      return at;
    }
  }
  return near < len ? ink_find_byte_in_set_rest(str, len, near, set) : len;
}

/** Read the first probe bytes inline, with 1 <= probe <= INK_BYTE_SET_SCAN_MIN. */
static inline size_t
ink_scan_ascii_set(const uint8_t* str, size_t len, size_t from, const uint32_t* set, size_t probe) {
  if (from >= len) {
    return len;
  }
  size_t near = len - from >= INK_BYTE_SET_SCAN_MIN ? from + probe : len;
  size_t at = from;
  while (ink_byte_in_ascii_set(set, str[at])) {
    if (++at == near) {
      return near == len ? len : ink_find_byte_not_in_ascii_set_rest(str, len, near, set);
    }
  }
  return at;
}

static inline size_t ink_find_byte_not_in_ascii_set(const uint8_t* str, size_t len, size_t from, const uint32_t* set) {
  return ink_scan_ascii_set(str, len, from, set, INK_BYTE_SET_PROBE);
}

/** `table` has 256 entries, and `set` has the bytes whose entries are not 0. */
static inline size_t
ink_find_byte_in_table(const uint8_t* str, size_t len, size_t from, const uint8_t* table, const uint8_t* set) {
  if (from >= len) {
    return len;
  }
  size_t near = len - from >= INK_BYTE_SET_SCAN_MIN ? from + INK_BYTE_SET_PROBE : len;
  size_t at = from;
  while (table[str[at]] == 0) {
    if (++at == near) {
      return near == len ? len : ink_find_byte_in_set_rest(str, len, near, set);
    }
  }
  return at;
}

/** Writes the bitmap of the entries of `table` that have any bit of `mask`. `size` is a multiple of 64. */
void ink_byte_set_of_table(uint8_t* set, const uint8_t* table, size_t size, uint8_t mask);
void ink_byte_set_of_table_scalar(uint8_t* set, const uint8_t* table, size_t size, uint8_t mask);

size_t ink_find_byte_in_set_scalar(const uint8_t* str, size_t len, size_t from, const uint8_t* set);
size_t ink_find_byte_not_in_ascii_set_scalar(const uint8_t* str, size_t len, size_t from, const uint32_t* set);

typedef struct {
  bool by_pair;
  size_t credit;
  size_t pair_until;
  size_t span;
} ink_pair_scan_t;

#define INK_PAIR_START_SPAN 512

static inline ink_pair_scan_t ink_pair_scan_begin(size_t from) {
  ink_pair_scan_t scan;
  scan.by_pair = true;
  scan.credit = 0;
  scan.pair_until = from < SIZE_MAX - INK_PAIR_START_SPAN ? from + INK_PAIR_START_SPAN : SIZE_MAX;
  scan.span = 0;
  return scan;
}

/** Rounded to whole blocks of 16 positions, which cost no more, so that none is left to search byte by byte. */
static inline size_t ink_pair_span_end(size_t from, size_t until, size_t end) {
  if (until >= end) {
    return end;
  }
  until += (from - until) & 15;
  return until < end ? until : end;
}

size_t ink_find_pair_adaptive_rest(
  ink_pair_scan_t* scan,
  const uint8_t* str,
  size_t from,
  size_t end,
  size_t k1,
  uint8_t b1,
  size_t k2,
  uint8_t b2
);

/** By the first byte alone with `memchr` while it is rare, and by the pair for growing spans while it is common. */
static inline size_t ink_find_pair_adaptive(
  ink_pair_scan_t* scan,
  const uint8_t* str,
  size_t from,
  size_t end,
  size_t k1,
  uint8_t b1,
  size_t k2,
  uint8_t b2
) {
  if (scan->by_pair && from < scan->pair_until) {
    size_t until = ink_pair_span_end(from, scan->pair_until, end);
    size_t found = ink_find_pair(str, from, until, k1, b1, k2, b2);
    if (found < until || until == end) {
      return found;
    }
    from = until;
  }
  return ink_find_pair_adaptive_rest(scan, str, from, end, k1, b1, k2, b2);
}

#define INK_TEDDY_MIN_LITERALS 2
#define INK_TEDDY_MAX_LITERALS 64

#define INK_TEDDY_BUCKETS 8

#define INK_TEDDY_MAX_MASKS 3

/** The literals are in a string, each a byte of its length (at least 1) and its bytes. */
typedef struct {
  uint8_t lo[INK_TEDDY_MAX_MASKS][16];
  uint8_t hi[INK_TEDDY_MAX_MASKS][16];
  uint32_t num_masks;
  uint8_t begins[INK_TEDDY_BUCKETS + 1];
  uint16_t offsets[INK_TEDDY_MAX_LITERALS];
  uint8_t lens[INK_TEDDY_MAX_LITERALS];
  /** Whether every literal is a byte; `bytes` has them then. */
  bool single_bytes;
  /** Whether each literal is a byte of its length and as many sets, each a bitmap of 32 bytes. */
  bool sets;
  uint8_t bytes[32];
} ink_teddy_t;

bool ink_teddy_valid(const uint8_t* lits, size_t len);

/** `lits` must be valid. */
void ink_teddy_init(ink_teddy_t* teddy, const uint8_t* lits, size_t len);

bool ink_teddy_valid_sets(const uint8_t* lits, size_t len);

/** `lits` must be valid. */
void ink_teddy_init_sets(ink_teddy_t* teddy, const uint8_t* lits, size_t len);

/** Returns `SIZE_MAX` for none. */
size_t ink_teddy_find(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

size_t
ink_teddy_find_scalar(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

size_t ink_teddy_rfind(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
);

size_t ink_teddy_rfind_scalar(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
);

#if !defined(NARAKU_NO_SIMD) && (defined(__x86_64__) || defined(_M_X64))
#define INK_BYTES_X86 1

bool ink_has_ssse3(void);
bool ink_has_avx2(void);

/** The CPU must have SSSE3. */
size_t ink_find_byte_in_set_ssse3(const uint8_t* str, size_t len, size_t from, const uint8_t* set);
size_t ink_find_byte_not_in_ascii_set_ssse3(const uint8_t* str, size_t len, size_t from, const uint32_t* set);

/** The CPU must have AVX2. */
size_t ink_find_byte_in_set_avx2(const uint8_t* str, size_t len, size_t from, const uint8_t* set);
size_t ink_find_byte_not_in_ascii_set_avx2(const uint8_t* str, size_t len, size_t from, const uint32_t* set);

/** The CPU must have SSSE3. */
size_t ink_teddy_find_ssse3(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

size_t ink_teddy_rfind_ssse3(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
);

/** The CPU must have AVX2. */
size_t ink_teddy_find_avx2(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

size_t ink_teddy_rfind_avx2(
  const ink_teddy_t* teddy,
  const uint8_t* lits,
  const uint8_t* str,
  size_t len,
  size_t from,
  size_t upto
);
#endif

#endif
