#ifndef NARAKU_INTERNAL_ENGINE_BYTES_H
#define NARAKU_INTERNAL_ENGINE_BYTES_H

// The searches of bytes for the prefilters: by SIMD where the host has it,
// and by their scalar versions, which find the same positions.

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/** The first position in `[from, len)` whose byte is `b1` or `b2`, or `len` for none. */
size_t ink_find_byte2(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2);

size_t ink_find_byte3(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3);

/**
 * The first position `i` in `[from, end)` from which the byte at `i + k1` is
 * `b1` and the one at `i + k2` is `b2`, or `end` for none. The caller makes
 * sure that those bytes are in the string for each `i`.
 */
size_t ink_find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);

size_t ink_find_byte2_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2);
size_t ink_find_byte3_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3);
size_t ink_find_pair_scalar(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);

/** The state of `ink_find_pair_adaptive` for one pair in one string, from a search to the next. */
typedef struct {
  /** Whether the searches go by the pair (otherwise by the first byte). */
  bool by_pair;
  /**
   * By the first byte, the bytes read by it and not spent on the positions it
   * found, each as many as the pair would read in the time it takes.
   */
  size_t credit;
  /** By the pair, the position up to which they go by it. */
  size_t pair_until;
  /** How many bytes they go by the pair the next time (0 at first). */
  size_t span;
} ink_pair_scan_t;

/** How many positions the adaptive searches go by the pair at first. */
#define INK_PAIR_START_SPAN 512

static inline ink_pair_scan_t ink_pair_scan_begin(size_t from) {
  ink_pair_scan_t scan;
  scan.by_pair = true;
  scan.credit = 0;
  scan.pair_until = from < SIZE_MAX - INK_PAIR_START_SPAN ? from + INK_PAIR_START_SPAN : SIZE_MAX;
  scan.span = 0;
  return scan;
}

/**
 * The end of a span by the pair that ends at `until`, rounded to whole blocks
 * of 16 positions from `from` (the positions past `until` in the last block
 * cost nothing more, and none is left to search byte by byte), and at most
 * `end`.
 */
static inline size_t ink_pair_span_end(size_t from, size_t until, size_t end) {
  if (until >= end) {
    return end;
  }
  until += (from - until) & 15;
  return until < end ? until : end;
}

/** `ink_find_pair_adaptive` out of a span by the pair. */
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

/**
 * `ink_find_pair`, faster where the first byte is rare: by the first byte
 * alone with `memchr`, which reads more bytes at a time, while it is rare
 * enough for the bytes read to pay for the positions found; and by the pair
 * for a span when it is common, with a longer span the next time.
 */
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

/** The most bytes of the fingerprints. */
#define INK_TEDDY_MAX_MASKS 3

/**
 * The literals sorted in 8 buckets, each a run of them so that those of a
 * prefix are in one, and the fingerprints of the buckets: for each of the
 * first `num_masks` bytes (at most the length of the shortest literal), the
 * masks by the low and the high nibble of the byte, whose bit `b` is set if a
 * literal of the bucket `b` has the nibble there. A position where the masks
 * of its bytes have a bucket in common may begin a literal of the bucket,
 * which the search then compares.
 *
 * The literals are in a string, each a byte of its length (at least 1) and
 * its bytes.
 */
typedef struct {
  uint8_t lo[INK_TEDDY_MAX_MASKS][16];
  uint8_t hi[INK_TEDDY_MAX_MASKS][16];
  uint32_t num_masks;
  /** The literals of the bucket `b`, from `begins[b]` to `begins[b + 1]`. */
  uint8_t begins[INK_TEDDY_BUCKETS + 1];
  /** The offset of the bytes of each literal in the string, and its length. */
  uint16_t offsets[INK_TEDDY_MAX_LITERALS];
  uint8_t lens[INK_TEDDY_MAX_LITERALS];
  /** Whether the search reads the blocks by SSSE3 (x86-64, if the processor has it). */
  bool ssse3;
} ink_teddy_t;

bool ink_teddy_valid(const uint8_t* lits, size_t len);

/** `lits` is valid. */
void ink_teddy_init(ink_teddy_t* teddy, const uint8_t* lits, size_t len);

/**
 * The first position in `[from, len)` where a literal is, or `SIZE_MAX` for
 * none: by SSSE3 or NEON in blocks of 16 positions whose bytes are in the
 * string, and the rest by the scalar version.
 */
size_t ink_teddy_find(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

size_t
ink_teddy_find_scalar(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

#endif
