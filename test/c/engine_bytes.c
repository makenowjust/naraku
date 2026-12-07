/**
 * The searches of bytes of the prefilters (naraku/internal/engine_bytes.h):
 * the searches by SIMD find the same positions as their scalar versions and
 * as a plain loop, on strings of the lengths up to `MAX_LEN`, from each
 * position: with the bytes found in the blocks of 16 bytes and in the bytes
 * after them, only at the last position, and nowhere. The adaptive search
 * for a pair also on long strings, where it goes by the first byte or by
 * the pair as the first byte is rare or common. The same for the search for
 * a set of literals by Teddy, on random sets of literals. Each string is in
 * a block of its own length, so that AddressSanitizer catches a read past
 * it.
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
  const char* fmt = "pair %02X at %zu, %02X at %zu in %s from %zu to %zu: %zu, not %zu";
  for (size_t from = 0; from <= end; from++) {
    size_t expected = plain_pair(str, from, end, k1, b1, k2, b2);
    size_t found = ink_find_pair(str, from, end, k1, b1, k2, b2);
    size_t scalar = ink_find_pair_scalar(str, from, end, k1, b1, k2, b2);
    CHECK(found == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, found, expected);
    CHECK(scalar == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, scalar, expected);
    // The adaptive search as it begins (by the pair), and by the first byte
    // (all zero) with nothing to spend.
    ink_pair_scan_t scans[2] = {ink_pair_scan_begin(from), {0}};
    for (size_t j = 0; j < 2; j++) {
      size_t adaptive = ink_find_pair_adaptive(&scans[j], str, from, end, k1, b1, k2, b2);
      CHECK(adaptive == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, adaptive, expected);
    }
  }
  // The adaptive searches again from after each position found, with one
  // state each.
  ink_pair_scan_t scans[2] = {ink_pair_scan_begin(0), {0}};
  for (size_t j = 0; j < 2; j++) {
    for (size_t from = 0; from < end;) {
      size_t expected = plain_pair(str, from, end, k1, b1, k2, b2);
      size_t adaptive = ink_find_pair_adaptive(&scans[j], str, from, end, k1, b1, k2, b2);
      CHECK(adaptive == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, adaptive, expected);
      from = expected + 1;
    }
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

// The adaptive search for a pair on long strings, from after each position
// found with one state as a search for a literal goes: the positions as
// `plain_pair` finds them, and whether it goes by the first byte where it
// is rare and by the pair where it is common.

// The length of the strings, longer than some spans by the pair.
#define ADAPTIVE_LEN 65536
#define ADAPTIVE_HALF (ADAPTIVE_LEN / 2)

// The bytes of the pairs, and the other bytes of the strings.
#define ADAPTIVE_B1 0x78
#define ADAPTIVE_B2 0x79
#define ADAPTIVE_OTHER 0x2D

// Whether the searches went by the pair after each position found, from
// `[0, end)` (`ADAPTIVE_LEN` of them at most), and after the last search.
typedef struct {
  size_t found[ADAPTIVE_LEN];
  bool by_pair[ADAPTIVE_LEN];
  size_t count;
  bool last_by_pair;
} pair_trace_t;

static void trace_pairs(pair_trace_t* t, const uint8_t* str, size_t end, size_t k1, size_t k2) {
  ink_pair_scan_t scan = ink_pair_scan_begin(0);
  t->count = 0;
  for (size_t from = 0; from <= end;) {
    size_t expected = plain_pair(str, from, end, k1, ADAPTIVE_B1, k2, ADAPTIVE_B2);
    size_t found = ink_find_pair_adaptive(&scan, str, from, end, k1, ADAPTIVE_B1, k2, ADAPTIVE_B2);
    CHECK(found == expected, "pair at %zu and %zu to %zu from %zu: %zu, not %zu", k1, k2, end, from, found, expected);
    if (expected == end) {
      break;
    }
    t->found[t->count] = expected;
    t->by_pair[t->count] = scan.by_pair;
    t->count++;
    from = expected + 1;
  }
  t->last_by_pair = scan.by_pair;
}

// Whether the searches went by the pair after each position found in
// `[lo, hi)`.
static void check_by_pair(const pair_trace_t* t, size_t lo, size_t hi, bool by_pair, const char* what) {
  size_t seen = 0;
  for (size_t i = 0; i < t->count; i++) {
    if (t->found[i] >= lo && t->found[i] < hi) {
      CHECK(t->by_pair[i] == by_pair, "%s: by the pair after %zu: %d", what, t->found[i], t->by_pair[i]);
      seen++;
    }
  }
  CHECK(seen > 0, "%s: no position found in [%zu, %zu)", what, lo, hi);
}

// Puts the first byte of the pair at the positions of `[lo, hi)` every
// `step`, then the pair every `pair_step` (at the multiples of them).
static void put_pairs(uint8_t* str, size_t lo, size_t hi, size_t step, size_t pair_step, size_t k1, size_t k2) {
  for (size_t i = lo; i < hi; i++) {
    if (i % step == 0) {
      str[i + k1] = ADAPTIVE_B1;
    }
  }
  for (size_t i = lo; i < hi; i++) {
    if (i % pair_step == 0) {
      str[i + k1] = ADAPTIVE_B1;
      str[i + k2] = ADAPTIVE_B2;
    }
  }
}

// Offsets of the pairs: the first byte after the second, before it, and far
// from it.
static const size_t ADAPTIVE_OFFSETS[][2] = {{0, 1}, {3, 0}, {1, 17}, {33, 2}};

static void test_find_pair_adaptive(const void* arg) {
  (void)arg;
  // Past the end of each string, as far as the farthest offset.
  size_t len = ADAPTIVE_LEN + 64;
  uint8_t* str = test_xmalloc(len);
  pair_trace_t* t = test_xmalloc(sizeof(pair_trace_t));
  for (size_t o = 0; o < sizeof(ADAPTIVE_OFFSETS) / sizeof(ADAPTIVE_OFFSETS[0]); o++) {
    size_t k1 = ADAPTIVE_OFFSETS[o][0];
    size_t k2 = ADAPTIVE_OFFSETS[o][1];
    size_t end = len - (k1 > k2 ? k1 : k2);

    // A rare first byte: by the first byte all along.
    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, ADAPTIVE_LEN, 1000, 3000, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 0, end, false, "rare");
    CHECK(!t->last_by_pair, "rare: by the pair at the end");

    // A common first byte, at every other position: by the pair all along.
    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, ADAPTIVE_LEN, 2, 500, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 0, end, true, "common");
    CHECK(t->last_by_pair, "common: by the first byte at the end");

    // Rare in the first half and common in the other: by the pair from a
    // little after the middle on.
    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, ADAPTIVE_HALF, 1000, 3000, k1, k2);
    put_pairs(str, ADAPTIVE_HALF, ADAPTIVE_LEN, 2, 500, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 0, ADAPTIVE_HALF, false, "rare, then common");
    check_by_pair(t, ADAPTIVE_HALF + 1000, end, true, "rare, then common");

    // Common at first and rare after it: by the first byte again after a
    // span by the pair.
    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, 600, 2, 100, k1, k2);
    put_pairs(str, 600, ADAPTIVE_LEN, 1000, 3000, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 100, 600, true, "common, then rare");
    check_by_pair(t, ADAPTIVE_HALF, end, false, "common, then rare");

    // A pair at the last position of the range, after a common first byte
    // (and no pair) and after none; and the same pair right after a shorter
    // range, which it is not in.
    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, ADAPTIVE_LEN, 2, ADAPTIVE_LEN, k1, k2);
    str[end - 1 + k1] = ADAPTIVE_B1;
    str[end - 1 + k2] = ADAPTIVE_B2;
    trace_pairs(t, str, end, k1, k2);
    CHECK(t->count == 1 && t->found[0] == end - 1, "common, a pair at the end: %zu found", t->count);
    trace_pairs(t, str, end - 1, k1, k2);
    CHECK(t->count == 0, "common, a pair after the range: %zu found", t->count);
    memset(str, ADAPTIVE_OTHER, len);
    str[end - 1 + k1] = ADAPTIVE_B1;
    str[end - 1 + k2] = ADAPTIVE_B2;
    trace_pairs(t, str, end, k1, k2);
    CHECK(t->count == 1 && t->found[0] == end - 1, "none, a pair at the end: %zu found", t->count);
    trace_pairs(t, str, end - 1, k1, k2);
    CHECK(t->count == 0, "none, a pair after the range: %zu found", t->count);
  }
  free(t);
  free(str);
}

// A random set of literals for Teddy, in its string (`lits`, at most
// `INK_TEDDY_MAX_LITERALS * 256` bytes): `n` literals of `shortest` to
// `longest` bytes of `alphabet` values from `base`, some of them the first
// bytes of another and others the same as another but their last byte.
// Returns the length of the string.
static size_t random_literals(
  test_rng_t* rng,
  uint8_t* lits,
  size_t n,
  size_t shortest,
  size_t longest,
  const uint8_t* base,
  uint32_t alphabet
) {
  size_t len = 0;
  size_t prev = SIZE_MAX;
  for (size_t i = 0; i < n; i++) {
    size_t k = test_rng_range(rng, (uint32_t)shortest, (uint32_t)longest);
    lits[len] = (uint8_t)k;
    for (size_t j = 0; j < k; j++) {
      lits[len + 1 + j] = base[test_rng_below(rng, alphabet)];
    }
    if (prev != SIZE_MAX && test_rng_below(rng, 3) == 0) {
      // The bytes of the previous literal, as far as they go.
      size_t common = lits[prev] < k ? lits[prev] : k;
      memcpy(lits + len + 1, lits + prev + 1, common - (common == k && k > shortest ? 1 : 0));
    }
    prev = len;
    len += 1 + k;
  }
  return len;
}

// Whether one of the literals of `lits` is at `at` of the string.
static bool literal_at(const uint8_t* lits, size_t lits_len, const uint8_t* str, size_t len, size_t at) {
  for (size_t i = 0; i < lits_len; i += 1 + (size_t)lits[i]) {
    size_t n = lits[i];
    if (n <= len - at && memcmp(str + at, lits + i + 1, n) == 0) {
      return true;
    }
  }
  return false;
}

static void check_teddy(const uint8_t* lits, size_t lits_len, const uint8_t* str, size_t len) {
  ink_teddy_t teddy;
  ink_teddy_init(&teddy, lits, lits_len);
  // The expected position from each one, from the end.
  size_t expected = SIZE_MAX;
  for (size_t from = len + 1; from-- > 0;) {
    if (from < len && literal_at(lits, lits_len, str, len, from)) {
      expected = from;
    }
    size_t found = ink_teddy_find(&teddy, lits, str, len, from);
    size_t scalar = ink_teddy_find_scalar(&teddy, lits, str, len, from);
    const char* fmt = "literals %s in %s from %zu: %zu, not %zu";
    CHECK(found == expected, fmt, test_hex(lits, lits_len), test_hex(str, len), from, found, expected);
    CHECK(scalar == expected, fmt, test_hex(lits, lits_len), test_hex(str, len), from, scalar, expected);
  }
}

// The bytes of the literals of few values (with the bytes of the high bit
// and their nibbles in other bytes).
static const uint8_t NIBBLES[] = {0x00, 0x61, 0x16, 0x80, 0xFF, 0x0F, 0xF0, 0x6A};

static void test_teddy(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x5465646479ULL);
  size_t rounds = test_by_depth(4, 16, 64);
  uint8_t lits[INK_TEDDY_MAX_LITERALS * 256];
  for (size_t len = 0; len <= MAX_LEN; len++) {
    uint8_t* str = test_xmalloc(len);
    for (size_t round = 0; round < rounds; round++) {
      // Up to 8 literals (one in a bucket) or more, of 1 to 3 bytes or more
      // at the least (the bytes of the fingerprints), up to more than 16.
      size_t n = round % 2 == 0 ? test_rng_range(&rng, 2, 8) : test_rng_range(&rng, 9, INK_TEDDY_MAX_LITERALS);
      size_t shortest = test_rng_range(&rng, 1, 4);
      size_t longest = shortest + test_rng_below(&rng, round % 3 == 0 ? 20 : 3);
      uint32_t alphabet = round % 4 < 2 ? 2 : 8;
      size_t lits_len = random_literals(&rng, lits, n, shortest, longest, NIBBLES, alphabet);
      for (size_t i = 0; i < len; i++) {
        str[i] = NIBBLES[test_rng_below(&rng, alphabet)];
      }
      check_teddy(lits, lits_len, str, len);
      // Other bytes, with literals here and there, and one that ends at the
      // end of the string.
      for (size_t i = 0; i < len; i++) {
        str[i] = (uint8_t)test_rng_below(&rng, 256);
      }
      for (size_t at = 0, i = 0; i < lits_len; i += 1 + (size_t)lits[i]) {
        size_t k = lits[i];
        if (k <= len && test_rng_below(&rng, 4) == 0) {
          at = test_rng_below(&rng, 2) == 0 ? len - k : test_rng_below(&rng, (uint32_t)(len - k + 1));
          memcpy(str + at, lits + i + 1, k);
        }
      }
      check_teddy(lits, lits_len, str, len);
    }
    free(str);
  }
}

static void test_teddy_valid(const void* arg) {
  (void)arg;
  static const struct {
    const char* lits;
    size_t len;
    bool valid;
  } cases[] = {
    {"", 0, false},
    {"\002ab", 3, false},
    {"\002ab\001c", 5, true},
    {"\002ab\000", 4, false},
    {"\002ab\002c", 5, false},
    {"\001a\001b\003abc", 8, true},
  };
  for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
    const uint8_t* lits = (const uint8_t*)cases[i].lits;
    CHECK(ink_teddy_valid(lits, cases[i].len) == cases[i].valid, "literals %s", test_hex(lits, cases[i].len));
  }
  // The most literals, and one more.
  uint8_t lits[2 * (INK_TEDDY_MAX_LITERALS + 1)];
  for (size_t i = 0; i < INK_TEDDY_MAX_LITERALS + 1; i++) {
    lits[2 * i] = 1;
    lits[2 * i + 1] = (uint8_t)i;
  }
  CHECK(ink_teddy_valid(lits, 2 * INK_TEDDY_MAX_LITERALS), "the most literals");
  CHECK(!ink_teddy_valid(lits, 2 * (INK_TEDDY_MAX_LITERALS + 1)), "one more than the most literals");
}

void engine_bytes_register(test_add_fn_t add) {
  add("engine_bytes/find_bytes", test_find_bytes, NULL);
  add("engine_bytes/find_pair", test_find_pair, NULL);
  add("engine_bytes/find_pair_adaptive", test_find_pair_adaptive, NULL);
  add("engine_bytes/teddy", test_teddy, NULL);
  add("engine_bytes/teddy_valid", test_teddy_valid, NULL);
}
