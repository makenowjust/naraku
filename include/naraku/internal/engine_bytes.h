#ifndef NARAKU_INTERNAL_ENGINE_BYTES_H
#define NARAKU_INTERNAL_ENGINE_BYTES_H

// The searches of bytes in the strings, for the prefilters of the programs
// (engine_prefilter.h): by SIMD where the host has it (see bytes.c), and by
// their scalar versions, which find the same positions (the tests compare
// them).

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/**
 * The first position in `[from, len)` of the string `str` whose byte is `b1`
 * or `b2`, or `len` for none (`from` is at most `len`).
 */
size_t ink_find_byte2(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2);

/** The same as `ink_find_byte2`, for a byte that is `b1`, `b2` or `b3`. */
size_t ink_find_byte3(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3);

/**
 * The first position `i` in `[from, end)` of the string `str` from which the
 * byte at the offset `k1` is `b1` and the one at the offset `k2` is `b2`, or
 * `end` for none: the two rare bytes of a literal, which a search finds
 * before it compares the whole literal. The caller makes sure that the
 * string has the bytes at `i + k1` and `i + k2` for each `i` (their
 * positions are below its length).
 */
size_t ink_find_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);

/** The scalar versions of the searches above. */
size_t ink_find_byte2_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2);
size_t ink_find_byte3_scalar(const uint8_t* str, size_t len, size_t from, uint8_t b1, uint8_t b2, uint8_t b3);
size_t ink_find_pair_scalar(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2);

/** The least and the most literals of a set of literals (`ink_teddy_t`). */
#define INK_TEDDY_MIN_LITERALS 2
#define INK_TEDDY_MAX_LITERALS 64

/** The number of the buckets of the literals of `ink_teddy_t`. */
#define INK_TEDDY_BUCKETS 8

/** The most bytes of the fingerprints of `ink_teddy_t`. */
#define INK_TEDDY_MAX_MASKS 3

/**
 * The tables of the search for a set of literals by Teddy: its literals
 * sorted in 8 buckets, each a run of them (so that those of a prefix are in
 * one), and the fingerprints of the buckets: for each of the first
 * `num_masks` bytes of the literals (as many as those of the shortest
 * literal, at most `INK_TEDDY_MAX_MASKS`), the masks of the buckets by the
 * low and the high nibble of the byte, whose bit `b` is set if a literal of
 * the bucket `b` has the nibble there. A position where the masks of its
 * bytes have a bucket in common may begin a literal of the bucket, which
 * the search then compares.
 *
 * The literals are in a string, each a byte of its length (at least 1) and
 * its bytes, from `INK_TEDDY_MIN_LITERALS` to `INK_TEDDY_MAX_LITERALS` of
 * them (`ink_teddy_valid`).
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

/** Whether the string `lits` of `len` bytes is a set of literals for `ink_teddy_t`. */
bool ink_teddy_valid(const uint8_t* lits, size_t len);

/** Makes the tables of the set of literals `lits` of `len` bytes (valid). */
void ink_teddy_init(ink_teddy_t* teddy, const uint8_t* lits, size_t len);

/**
 * The first position in `[from, len)` of the string `str` where a literal of
 * the set of `teddy` (the string `lits` of its tables) is, or `SIZE_MAX` for
 * none (`from` is at most `len`): by SSSE3 or NEON, in blocks of 16 positions
 * whose bytes are in the string, and the rest by the scalar version.
 */
size_t ink_teddy_find(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

/** The scalar version of `ink_teddy_find`. */
size_t
ink_teddy_find_scalar(const ink_teddy_t* teddy, const uint8_t* lits, const uint8_t* str, size_t len, size_t from);

#endif
