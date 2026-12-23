/**
 * Each string is in a block of its own length, so that AddressSanitizer catches a read past it.
 */

#include "test_support.h"

#include <naraku/internal/engine/bytes.h>

#include <stdlib.h>
#include <string.h>

#define MAX_LEN 100

static size_t plain_find(const uint8_t* str, size_t len, size_t from, const uint8_t* bytes, size_t n) {
  for (size_t at = from; at < len; at++) {
    if (memchr(bytes, str[at], n) != NULL) {
      return at;
    }
  }
  return len;
}

static size_t plain_pair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  for (size_t at = from; at < end; at++) {
    if (str[at + k1] == b1 && str[at + k2] == b2) {
      return at;
    }
  }
  return end;
}

static size_t plain_rpair(const uint8_t* str, size_t from, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  for (size_t at = end; at > from; at--) {
    if (str[at - 1 + k1] == b1 && str[at - 1 + k2] == b2) {
      return at - 1;
    }
  }
  return SIZE_MAX;
}

typedef enum {
  STRING_RANDOM,
  STRING_DENSE,
  STRING_ONE,
  STRING_LAST,
  STRING_NONE,
  STRING_KINDS,
} string_kind_t;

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

static bool in_set(const uint8_t* set, uint8_t b) {
  return ((set[b >> 3] >> (b & 7)) & 1) != 0;
}

static void check_set(const uint8_t* set, const uint8_t* str, size_t len, size_t from) {
  uint32_t ascii[4] = {0};
  uint8_t table[256];
  for (unsigned b = 0; b < 256; b++) {
    table[b] = in_set(set, (uint8_t)b);
    if (b < 0x80) {
      ascii[b >> 5] |= (uint32_t)table[b] << (b & 31);
    }
  }
  size_t in = len;
  size_t out = len;
  for (size_t at = from; at < len; at++) {
    in = in == len && table[str[at]] != 0 ? at : in;
    out = out == len && (str[at] >= 0x80 || table[str[at]] == 0) ? at : out;
  }
  const char* fmt = "%s from %zu";
  CHECK(ink_find_byte_in_set(str, len, from, set) == in, fmt, test_hex(str, len), from);
  CHECK(ink_find_byte_in_table(str, len, from, table, set) == in, fmt, test_hex(str, len), from);
  CHECK(ink_find_byte_not_in_ascii_set(str, len, from, ascii) == out, fmt, test_hex(str, len), from);
#if defined(INK_BYTES_X86)
  if (ink_has_ssse3()) {
    CHECK(ink_find_byte_in_set_ssse3(str, len, from, set) == in, fmt, test_hex(str, len), from);
    CHECK(ink_find_byte_not_in_ascii_set_ssse3(str, len, from, ascii) == out, fmt, test_hex(str, len), from);
  }
#endif
}

static void check_set_of_table(const uint8_t* set) {
  static const uint8_t MASKS[] = {1, 2, 0xFF};
  for (size_t i = 0; i < sizeof(MASKS); i++) {
    uint8_t table[256];
    for (unsigned b = 0; b < 256; b++) {
      table[b] = in_set(set, (uint8_t)b) ? (MASKS[i] == 0xFF ? 0x80 : 3) : (uint8_t)~MASKS[i];
    }
    uint8_t found[32];
    uint8_t scalar[32];
    ink_byte_set_of_table(found, table, sizeof(table), MASKS[i]);
    ink_byte_set_of_table_scalar(scalar, table, sizeof(table), MASKS[i]);
    CHECK(memcmp(found, set, sizeof(found)) == 0, "mask %u: %s", MASKS[i], test_hex(found, sizeof(found)));
    CHECK(memcmp(scalar, set, sizeof(scalar)) == 0, "mask %u: %s", MASKS[i], test_hex(scalar, sizeof(scalar)));
  }
}

static void test_byte_sets(const void* arg) {
  (void)arg;
  // ASCII but `"`, all but `a`, and 0x7F and 0x80, each with a byte in it and one out of it.
  static const struct {
    uint8_t first;
    uint8_t last;
    uint8_t flipped;
    uint8_t in;
    uint8_t out;
  } SETS[] = {{0x00, 0x7F, '"', 'a', '"'}, {0x00, 0xFF, 'a', 0xE3, 'a'}, {0x7F, 0x80, 0xFF, 0x80, 'a'}};
  for (size_t i = 0; i < sizeof(SETS) / sizeof(SETS[0]); i++) {
    uint8_t set[32] = {0};
    for (unsigned b = SETS[i].first; b <= SETS[i].last; b++) {
      set[b >> 3] |= (uint8_t)(1U << (b & 7));
    }
    set[SETS[i].flipped >> 3] ^= (uint8_t)(1U << (SETS[i].flipped & 7));
    check_set_of_table(set);
    for (size_t len = 0; len <= MAX_LEN; len++) {
      uint8_t* str = test_xmalloc(len == 0 ? 1 : len);
      for (int k = 0; k < 2; k++) {
        for (size_t at = 0; at <= len; at++) {
          memset(str, k == 0 ? SETS[i].out : SETS[i].in, len);
          if (at < len) {
            str[at] = k == 0 ? SETS[i].in : SETS[i].out;
          }
          check_set(set, str, len, 0);
          check_set(set, str, len, len / 3);
        }
      }
      free(str);
    }
  }
}

// The offsets of the pairs: in a block, at its end, after it, and far.
static const size_t PAIR_OFFSETS[] = {0, 1, 2, 7, 15, 16, 17, 33};
#define NUM_PAIR_OFFSETS (sizeof(PAIR_OFFSETS) / sizeof(PAIR_OFFSETS[0]))

#define PAIR_FMT "pair %02X at %zu, %02X at %zu in %s from %zu to %zu: %zu, not %zu"

static void check_pair(const uint8_t* str, size_t len, size_t end, size_t k1, uint8_t b1, size_t k2, uint8_t b2) {
  const char* fmt = PAIR_FMT;
  for (size_t from = 0; from <= end; from++) {
    size_t expected = plain_pair(str, from, end, k1, b1, k2, b2);
    size_t found = ink_find_pair(str, from, end, k1, b1, k2, b2);
    size_t scalar = ink_find_pair_scalar(str, from, end, k1, b1, k2, b2);
    CHECK(found == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, found, expected);
    CHECK(scalar == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, scalar, expected);
    ink_pair_scan_t scans[2] = {ink_pair_scan_begin(from), {0}};
    for (size_t j = 0; j < 2; j++) {
      size_t adaptive = ink_find_pair_adaptive(&scans[j], str, from, end, k1, b1, k2, b2);
      CHECK(adaptive == expected, fmt, b1, k1, b2, k2, test_hex(str, len), from, end, adaptive, expected);
    }
    expected = plain_rpair(str, from, end, k1, b1, k2, b2);
    found = ink_rfind_pair(str, from, end, k1, b1, k2, b2);
    scalar = ink_rfind_pair_scalar(str, from, end, k1, b1, k2, b2);
    CHECK(found == expected, "back: " PAIR_FMT, b1, k1, b2, k2, test_hex(str, len), from, end, found, expected);
    CHECK(scalar == expected, "back: " PAIR_FMT, b1, k1, b2, k2, test_hex(str, len), from, end, scalar, expected);
  }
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
        size_t end = len - far;
        for (size_t j = 0; j < len; j++) {
          str[j] = DENSE[test_rng_below(&rng, 4)];
        }
        uint8_t b1 = DENSE[test_rng_below(&rng, 4)];
        uint8_t b2 = k1 == k2 ? b1 : DENSE[test_rng_below(&rng, 4)];
        check_pair(str, len, end, k1, b1, k2, b2);
        check_pair(str, len, end, k1, b1, k2, (uint8_t)(b1 ^ 1));
        b1 = ABSENT[test_rng_below(&rng, 4)];
        b2 = k1 == k2 ? b1 : ABSENT[test_rng_below(&rng, 4)];
        check_pair(str, len, end, k1, b1, k2, b2);
        str[end - 1 + k1] = b1;
        str[end - 1 + k2] = b2;
        check_pair(str, len, end, k1, b1, k2, b2);
        check_pair(str, len, end - 1, k1, b1, k2, b2);
      }
    }
    free(str);
  }
}

// The adaptive search for a pair goes by the first byte where it is rare and by the pair where it is common.

// Longer than some spans by the pair.
#define ADAPTIVE_LEN 65536
#define ADAPTIVE_HALF (ADAPTIVE_LEN / 2)

#define ADAPTIVE_B1 0x78
#define ADAPTIVE_B2 0x79
#define ADAPTIVE_OTHER 0x2D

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

static const size_t ADAPTIVE_OFFSETS[][2] = {{0, 1}, {3, 0}, {1, 17}, {33, 2}};

static void test_find_pair_adaptive(const void* arg) {
  (void)arg;
  size_t len = ADAPTIVE_LEN + 64;
  uint8_t* str = test_xmalloc(len);
  pair_trace_t* t = test_xmalloc(sizeof(pair_trace_t));
  for (size_t o = 0; o < sizeof(ADAPTIVE_OFFSETS) / sizeof(ADAPTIVE_OFFSETS[0]); o++) {
    size_t k1 = ADAPTIVE_OFFSETS[o][0];
    size_t k2 = ADAPTIVE_OFFSETS[o][1];
    size_t end = len - (k1 > k2 ? k1 : k2);

    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, ADAPTIVE_LEN, 1000, 3000, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 0, end, false, "rare");
    CHECK(!t->last_by_pair, "rare: by the pair at the end");

    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, ADAPTIVE_LEN, 2, 500, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 0, end, true, "common");
    CHECK(t->last_by_pair, "common: by the first byte at the end");

    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, ADAPTIVE_HALF, 1000, 3000, k1, k2);
    put_pairs(str, ADAPTIVE_HALF, ADAPTIVE_LEN, 2, 500, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 0, ADAPTIVE_HALF, false, "rare, then common");
    check_by_pair(t, ADAPTIVE_HALF + 1000, end, true, "rare, then common");

    memset(str, ADAPTIVE_OTHER, len);
    put_pairs(str, 1, 600, 2, 100, k1, k2);
    put_pairs(str, 600, ADAPTIVE_LEN, 1000, 3000, k1, k2);
    trace_pairs(t, str, end, k1, k2);
    check_by_pair(t, 100, 600, true, "common, then rare");
    check_by_pair(t, ADAPTIVE_HALF, end, false, "common, then rare");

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

// Some of the literals are the first bytes of the previous one or it but its last byte.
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
      size_t common = lits[prev] < k ? lits[prev] : k;
      memcpy(lits + len + 1, lits + prev + 1, common - (common == k && k > shortest ? 1 : 0));
    }
    prev = len;
    len += 1 + k;
  }
  return len;
}

static bool literal_at(const uint8_t* lits, size_t lits_len, const uint8_t* str, size_t len, size_t at) {
  for (size_t i = 0; i < lits_len; i += 1 + (size_t)lits[i]) {
    size_t n = lits[i];
    if (n <= len - at && memcmp(str + at, lits + i + 1, n) == 0) {
      return true;
    }
  }
  return false;
}

static bool set_literal_at(const uint8_t* lits, size_t lits_len, const uint8_t* str, size_t len, size_t at) {
  for (size_t i = 0; i < lits_len; i += 1 + 32 * (size_t)lits[i]) {
    size_t n = lits[i];
    size_t k = 0;
    while (k < n && k < len - at && ((lits[i + 1 + 32 * k + (str[at + k] >> 3)] >> (str[at + k] & 7)) & 1) != 0) {
      k++;
    }
    if (k == n) {
      return true;
    }
  }
  return false;
}

static bool
teddy_literal_at(bool sets, const uint8_t* lits, size_t lits_len, const uint8_t* str, size_t len, size_t at) {
  return sets ? set_literal_at(lits, lits_len, str, len, at) : literal_at(lits, lits_len, str, len, at);
}

static void check_teddy(bool sets, const uint8_t* lits, size_t lits_len, const uint8_t* str, size_t len) {
  ink_teddy_t teddy;
  if (sets) {
    ink_teddy_init_sets(&teddy, lits, lits_len);
  } else {
    ink_teddy_init(&teddy, lits, lits_len);
  }
  size_t expected = SIZE_MAX;
  for (size_t from = len + 1; from-- > 0;) {
    if (from < len && teddy_literal_at(sets, lits, lits_len, str, len, from)) {
      expected = from;
    }
    size_t found = ink_teddy_find(&teddy, lits, str, len, from);
    size_t scalar = ink_teddy_find_scalar(&teddy, lits, str, len, from);
    const char* fmt = "literals %s in %s from %zu: %zu, not %zu";
    CHECK(found == expected, fmt, test_hex(lits, lits_len), test_hex(str, len), from, found, expected);
    CHECK(scalar == expected, fmt, test_hex(lits, lits_len), test_hex(str, len), from, scalar, expected);
#if defined(INK_BYTES_X86)
    if (ink_has_ssse3()) {
      size_t ssse3 = ink_teddy_find_ssse3(&teddy, lits, str, len, from);
      CHECK(ssse3 == expected, fmt, test_hex(lits, lits_len), test_hex(str, len), from, ssse3, expected);
    }
    if (ink_has_avx2()) {
      size_t avx2 = ink_teddy_find_avx2(&teddy, lits, str, len, from);
      CHECK(avx2 == expected, fmt, test_hex(lits, lits_len), test_hex(str, len), from, avx2, expected);
    }
#endif
  }
  static const size_t FROMS[] = {0, 1, 17};
  for (size_t f = 0; f < sizeof(FROMS) / sizeof(FROMS[0]) && FROMS[f] <= len + 1; f++) {
    size_t from = FROMS[f];
    size_t last = SIZE_MAX;
    for (size_t upto = from; upto <= len + 1; upto++) {
      if (upto < len && teddy_literal_at(sets, lits, lits_len, str, len, upto)) {
        last = upto;
      }
      size_t found = ink_teddy_rfind(&teddy, lits, str, len, from, upto);
      size_t scalar = ink_teddy_rfind_scalar(&teddy, lits, str, len, from, upto);
      const char* fmt = "literals %s in %s back from %zu to %zu: %zu, not %zu";
      CHECK(found == last, fmt, test_hex(lits, lits_len), test_hex(str, len), upto, from, found, last);
      CHECK(scalar == last, fmt, test_hex(lits, lits_len), test_hex(str, len), upto, from, scalar, last);
#if defined(INK_BYTES_X86)
      if (ink_has_ssse3()) {
        size_t ssse3 = ink_teddy_rfind_ssse3(&teddy, lits, str, len, from, upto);
        CHECK(ssse3 == last, fmt, test_hex(lits, lits_len), test_hex(str, len), upto, from, ssse3, last);
      }
      if (ink_has_avx2()) {
        size_t avx2 = ink_teddy_rfind_avx2(&teddy, lits, str, len, from, upto);
        CHECK(avx2 == last, fmt, test_hex(lits, lits_len), test_hex(str, len), upto, from, avx2, last);
      }
#endif
    }
  }
}

// Bytes of few values whose nibbles appear in other bytes.
static const uint8_t NIBBLES[] = {0x00, 0x61, 0x16, 0x80, 0xFF, 0x0F, 0xF0, 0x6A};

static void test_teddy(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x5465646479ULL);
  size_t rounds = test_by_depth(4, 16, 64);
  uint8_t lits[INK_TEDDY_MAX_LITERALS * 256];
  for (size_t len = 0; len <= MAX_LEN; len++) {
    uint8_t* str = test_xmalloc(len);
    for (size_t round = 0; round < rounds; round++) {
      size_t n = round % 2 == 0 ? test_rng_range(&rng, INK_TEDDY_MIN_LITERALS, INK_TEDDY_BUCKETS)
                                : test_rng_range(&rng, INK_TEDDY_BUCKETS + 1, INK_TEDDY_MAX_LITERALS);
      size_t shortest = test_rng_range(&rng, 1, INK_TEDDY_MAX_MASKS + 1);
      size_t longest = shortest + test_rng_below(&rng, round % 3 == 0 ? 20 : 3);
      if (round % 5 == 4) {
        // Single bytes, which are found by their set.
        shortest = 1;
        longest = 1;
      }
      uint32_t alphabet = round % 4 < 2 ? 2 : 8;
      size_t lits_len = random_literals(&rng, lits, n, shortest, longest, NIBBLES, alphabet);
      for (size_t i = 0; i < len; i++) {
        str[i] = NIBBLES[test_rng_below(&rng, alphabet)];
      }
      check_teddy(false, lits, lits_len, str, len);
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
      check_teddy(false, lits, lits_len, str, len);
    }
    free(str);
  }
}

// Each set has one or two of the bytes, as a byte and the other of its case.
static void test_teddy_sets(const void* arg) {
  (void)arg;
  test_rng_t rng = test_rng_new(0x5365747354ULL);
  size_t rounds = test_by_depth(4, 16, 64);
  static uint8_t lits[INK_TEDDY_MAX_LITERALS * (1 + 32 * 8)];
  for (size_t len = 0; len <= MAX_LEN; len++) {
    uint8_t* str = test_xmalloc(len);
    for (size_t round = 0; round < rounds; round++) {
      size_t n = round % 2 == 0 ? test_rng_range(&rng, 1, INK_TEDDY_BUCKETS)
                                : test_rng_range(&rng, INK_TEDDY_BUCKETS + 1, INK_TEDDY_MAX_LITERALS);
      size_t shortest = round % 5 == 4 ? 1 : test_rng_range(&rng, 1, INK_TEDDY_MAX_MASKS + 1);
      size_t longest = round % 5 == 4 ? 1 : shortest + test_rng_below(&rng, 5);
      uint32_t alphabet = round % 4 < 2 ? 2 : 8;
      size_t lits_len = 0;
      for (size_t i = 0; i < n; i++) {
        size_t k = test_rng_range(&rng, (uint32_t)shortest, (uint32_t)longest);
        lits[lits_len] = (uint8_t)k;
        memset(lits + lits_len + 1, 0, 32 * k);
        for (size_t j = 0; j < k; j++) {
          uint8_t* set = lits + lits_len + 1 + 32 * j;
          uint8_t b = NIBBLES[test_rng_below(&rng, alphabet)];
          set[b >> 3] |= (uint8_t)(1U << (b & 7));
          if (test_rng_below(&rng, 2) == 0) {
            uint8_t c = (uint8_t)(b ^ 0x20);
            set[c >> 3] |= (uint8_t)(1U << (c & 7));
          }
        }
        lits_len += 1 + 32 * k;
      }
      CHECK(ink_teddy_valid_sets(lits, lits_len), "literals of sets %s", test_hex(lits, lits_len));
      for (size_t i = 0; i < len; i++) {
        uint8_t b = NIBBLES[test_rng_below(&rng, alphabet)];
        str[i] = test_rng_below(&rng, 2) == 0 ? b : (uint8_t)(b ^ 0x20);
      }
      check_teddy(true, lits, lits_len, str, len);
    }
    free(str);
  }
}

static void
check_teddy_finds(bool sets, const uint8_t* lits, size_t lits_len, const char* text, const size_t* expected) {
  size_t len = strlen(text);
  uint8_t* str = test_xmalloc(len);
  memcpy(str, text, len);
  ink_teddy_t teddy;
  if (sets) {
    ink_teddy_init_sets(&teddy, lits, lits_len);
  } else {
    ink_teddy_init(&teddy, lits, lits_len);
  }
  size_t from = 0;
  for (size_t i = 0;; i++) {
    size_t found = ink_teddy_find(&teddy, lits, str, len, from);
    size_t scalar = ink_teddy_find_scalar(&teddy, lits, str, len, from);
    CHECK_FOUND(found, expected[i], "teddy", str, len, from);
    CHECK_FOUND(scalar, expected[i], "teddy by bytes", str, len, from);
#if defined(INK_BYTES_X86)
    if (ink_has_ssse3()) {
      size_t ssse3 = ink_teddy_find_ssse3(&teddy, lits, str, len, from);
      CHECK_FOUND(ssse3, expected[i], "teddy by SSSE3", str, len, from);
    }
    if (ink_has_avx2()) {
      size_t avx2 = ink_teddy_find_avx2(&teddy, lits, str, len, from);
      CHECK_FOUND(avx2, expected[i], "teddy by AVX2", str, len, from);
    }
#endif
    if (expected[i] == SIZE_MAX) {
      break;
    }
    from = expected[i] + 1;
  }
  free(str);
}

static void set_bytes(uint8_t* set, const char* bytes) {
  for (; *bytes != '\0'; bytes++) {
    set[(uint8_t)*bytes >> 3] |= (uint8_t)(1U << ((uint8_t)*bytes & 7));
  }
}

static void test_teddy_masks(const void* arg) {
  (void)arg;
  const char* text =
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1234567aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa12"
    "aaaaaaaaaaaaaaaaaaaa4567aaa";
  static const size_t ONE[] = {40, 41, 77, SIZE_MAX};
  static const size_t TWO[] = {40, 42, 77, SIZE_MAX};
  static const size_t THREE[] = {40, 43, 99, SIZE_MAX};
  check_teddy_finds(false, (const uint8_t*)"\0011\00223", 5, text, ONE);
  check_teddy_finds(false, (const uint8_t*)"\00212\003345", 7, text, TWO);
  check_teddy_finds(false, (const uint8_t*)"\003123\0044567", 9, text, THREE);

  uint8_t lits[1 + 2 * 32] = {2};
  set_bytes(lits + 1, "0123456789");
  set_bytes(lits + 33, "\t\n\v\f\r 0123456789");
  static const size_t DIGIT_SPACE[] = {40, 94, SIZE_MAX};
  check_teddy_finds(
    true,
    lits,
    sizeof(lits),
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2xaaaaaaaaaaaaaaaaaaaa34aaa",
    DIGIT_SPACE
  );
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
  uint8_t lits[2 * (INK_TEDDY_MAX_LITERALS + 1)];
  for (size_t i = 0; i < INK_TEDDY_MAX_LITERALS + 1; i++) {
    lits[2 * i] = 1;
    lits[2 * i + 1] = (uint8_t)i;
  }
  CHECK(ink_teddy_valid(lits, 2 * INK_TEDDY_MAX_LITERALS), "the most literals");
  CHECK(!ink_teddy_valid(lits, 2 * (INK_TEDDY_MAX_LITERALS + 1)), "one more than the most literals");
  uint8_t sets[2 * (1 + 32)] = {1};
  sets[33] = 1;
  CHECK(ink_teddy_valid_sets(sets, 33), "a literal of a set");
  CHECK(ink_teddy_valid_sets(sets, 66), "two literals of a set each");
  CHECK(!ink_teddy_valid_sets(sets, 32), "a literal of a set cut short");
  CHECK(!ink_teddy_valid_sets(sets, 0), "no literal of sets");
  sets[33] = 0;
  CHECK(!ink_teddy_valid_sets(sets, 66), "a literal of no set");
}

void engine_bytes_register(test_add_fn_t add) {
  add("engine_bytes/find_bytes", test_find_bytes, NULL);
  add("engine_bytes/byte_sets", test_byte_sets, NULL);
  add("engine_bytes/find_pair", test_find_pair, NULL);
  add("engine_bytes/find_pair_adaptive", test_find_pair_adaptive, NULL);
  add("engine_bytes/teddy", test_teddy, NULL);
  add("engine_bytes/teddy_sets", test_teddy_sets, NULL);
  add("engine_bytes/teddy_masks", test_teddy_masks, NULL);
  add("engine_bytes/teddy_valid", test_teddy_valid, NULL);
}
