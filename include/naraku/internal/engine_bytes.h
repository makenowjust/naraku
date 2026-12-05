#ifndef NARAKU_INTERNAL_ENGINE_BYTES_H
#define NARAKU_INTERNAL_ENGINE_BYTES_H

// The searches of bytes in the strings, for the prefilters of the programs
// (engine_prefilter.h): by SIMD where the host has it (see bytes.c), and by
// their scalar versions, which find the same positions (the tests compare
// them).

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

#endif
