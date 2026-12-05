/**
 * The searches of bytes of the prefilters (naraku/internal/engine_bytes.h):
 * the searches by SIMD find the same positions as their scalar versions and
 * as a plain loop, on strings of the lengths up to `MAX_LEN`, from each
 * position: with the bytes found in the blocks of 16 bytes and in the bytes
 * after them, only at the last position, and nowhere. Each string is in a
 * block of its own length, so that AddressSanitizer catches a read past it.
 */

#include "test_support.h"

#include <naraku/internal/engine_bytes.h>

#include <stdlib.h>
#include <string.h>

// The longest string: some blocks of 16 bytes and the bytes after them.
#define MAX_LEN 100

// The first position in `[from, len)` whose byte is one of the `n` bytes,
// or `len`.
static size_t plain_find(const uint8_t* str, size_t len, size_t from, const uint8_t* bytes, size_t n) {
  for (size_t at = from; at < len; at++) {
    if (memchr(bytes, str[at], n) != NULL) {
      return at;
    }
  }
  return len;
}

// The first position `i` in `[from, end)` with `str[i + k1] == b1` and
// `str[i + k2] == b2`, or `end`.
static size_t plain_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  for (size_t at = from; at < end; at++) {
    if (str[at + k1] == b1 && str[at + k2] == b2) {
      return at;
    }
  }
  return end;
}

// The kinds of the strings of the searches of bytes.
typedef enum {
  // Random bytes, the bytes looked for among them.
  STRING_RANDOM,
  // Bytes of few values, which the bytes looked for are.
  STRING_DENSE,
  // One byte looked for, at a random position.
  STRING_ONE,
  // One byte looked for, at the last position.
  STRING_LAST,
  // None of the bytes looked for.
  STRING_NONE,
  STRING_KINDS,
} string_kind_t;

// The bytes of the strings of few values (with the bytes of the high bit),
// and the bytes looked for that are not in them.
static const uint8_t DENSE[] = {0x00, 0x61, 0x80, 0xFF};
static const uint8_t ABSENT[] = {0x0A, 0x62, 0x7F, 0xFE};

static void fill_string(test_rng_t* rng, string_kind_t kind, uint8_t* str, size_t len, uint8_t* bytes) {
  for (size_t i = 0; i < 3; i++) {
    bytes[i] = kind == STRING_RANDOM  ? (uint8_t)test_rng_below(rng, 256)
               : kind == STRING_DENSE ? DENSE[test_rng_below(rng, 4)]
                                      : ABSENT[test_rng_below(rng, 4)];
  }
  for (size_t i = 0; i < len; i++) {
    str[i] = kind == STRING_RANDOM ? (uint8_t)test_rng_below(rng, 256) : DENSE[test_rng_below(rng, 4)];
  }
  if (len > 0 && (kind == STRING_ONE || kind == STRING_LAST)) {
    str[kind == STRING_ONE ? test_rng_below(rng, (uint32_t)len) : len - 1] = bytes[test_rng_below(rng, 3)];
  }
}

// Checks a position found against the expected one (the message is made
// only on a failure).
#define CHECK_FOUND(actual, expected, what, str, len, from) \
  CHECK(                                                    \
    (actual) == (expected),                                 \
    "%s in %s from %zu: %zu, not %zu",                      \
    what,                                                   \
    test_hex(str, len),                                     \
    from,                                                   \
    (size_t)(actual),                                       \
    (size_t)(expected)                                      \
  )

static void test_find_bytes(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x427974657346ULL);
  size_t rounds = test_by_depth(2, 8, 32);
  for (size_t len = 0; len <= MAX_LEN; len++) {
    for (size_t round = 0; round < rounds * STRING_KINDS; round++) {
      string_kind_t kind = (string_kind_t)(round % STRING_KINDS);
      uint8_t* str = test_xmalloc(len);
      uint8_t b[3];
      fill_string(&rng, kind, str, len, b);
      for (size_t from = 0; from <= len; from++) {
        size_t expected = plain_find(str, len, from, b, 2);
        CHECK_FOUND(ink_find_byte2(str, len, from, b[0], b[1]), expected, test_hex(b, 2), str, len, from);
        CHECK_FOUND(ink_find_byte2_scalar(str, len, from, b[0], b[1]), expected, test_hex(b, 2), str, len, from);
        expected = plain_find(str, len, from, b, 3);
        CHECK_FOUND(ink_find_byte3(str, len, from, b[0], b[1], b[2]), expected, test_hex(b, 3), str, len, from);
        CHECK_FOUND(ink_find_byte3_scalar(str, len, from, b[0], b[1], b[2]), expected, test_hex(b, 3), str, len, from);
      }
      free(str);
    }
  }
}

// The offsets of the pairs: in a block, at its end, after it, and far.
static const size_t PAIR_OFFSETS[] = {0, 1, 2, 7, 15, 16, 17, 33};
#define NUM_PAIR_OFFSETS (sizeof(PAIR_OFFSETS) / sizeof(PAIR_OFFSETS[0]))

static void check_pair(const uint8_t* str, size_t len, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  for (size_t from = 0; from <= end; from++) {
    size_t expected = plain_pair(str, from, end, k1, b1, k2, b2);
    size_t found = ink_find_pair(str, from, end, k1, b1, k2, b2);
    size_t scalar = ink_find_pair_scalar(str, from, end, k1, b1, k2, b2);
    const char* fmt = "pair %02X at %zu, %02X at %zu in %s from %zu to %zu: %zu, not %zu";
    CHECK(found == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, found, expected);
    CHECK(scalar == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, scalar, expected);
  }
}

static void test_find_pair(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x50616972ULL);
  size_t rounds = test_by_depth(2, 8, 32);
  for (size_t len = 0; len <= MAX_LEN; len++) {
    uint8_t* str = test_xmalloc(len);
    for (size_t round = 0; round < rounds; round++) {
      for (size_t i = 0; i < NUM_PAIR_OFFSETS * NUM_PAIR_OFFSETS; i++) {
        size_t k1 = PAIR_OFFSETS[i / NUM_PAIR_OFFSETS];
        size_t k2 = PAIR_OFFSETS[i % NUM_PAIR_OFFSETS];
        size_t far = k1 > k2 ? k1 : k2;
        if (far >= len) {
          continue;
        }
        // The positions up to the last one whose bytes are in the string.
        size_t end = len - far;
        // Bytes of few values, with pairs of them here and there.
        for (size_t j = 0; j < len; j++) {
          str[j] = DENSE[test_rng_below(&rng, 4)];
        }
        uint8_t b1 = DENSE[test_rng_below(&rng, 4)];
        uint8_t b2 = k1 == k2 ? b1 : DENSE[test_rng_below(&rng, 4)];
        check_pair(str, len, end, k1, b1, k2, b2);
        // The first byte of the pair here and there, the second nowhere.
        check_pair(str, len, end, k1, b1, k2, (uint8_t)(b1 ^ 1));
        // The pair only at the last position, or nowhere.
        b1 = ABSENT[test_rng_below(&rng, 4)];
        b2 = k1 == k2 ? b1 : ABSENT[test_rng_below(&rng, 4)];
        check_pair(str, len, end, k1, b1, k2, b2);
        str[end - 1 + k1] = b1;
        str[end - 1 + k2] = b2;
        check_pair(str, len, end, k1, b1, k2, b2);
        // A shorter range than the string allows.
        check_pair(str, len, end - 1, k1, b1, k2, b2);
      }
    }
    free(str);
  }
}

void engine_bytes_register(test_add_fn_t add) {
  add("engine_bytes/find_bytes", test_find_bytes, NULL);
  add("engine_bytes/find_pair", test_find_pair, NULL);
}
