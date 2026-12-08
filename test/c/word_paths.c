/**
 * The paths that read 8 bytes at a time, against the walk by `nk_scheme_next`.
 *
 * Each input ends its own allocation, at each of the 8 alignments, so that a
 * checker of memory safety catches a word read beyond the end.
 */

#include "test_support.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_LEN 33

typedef struct {
  uint8_t* block;
  uint8_t* p;
} placed_t;

static placed_t place(const uint8_t* bytes, size_t n, size_t offset) {
  uint8_t* block = test_xmalloc(offset + n);
  CHECK((uintptr_t)block % 8 == 0, "an allocation at %p, not aligned to 8 bytes", (void*)block);
  memcpy(block + offset, bytes, n);
  return (placed_t){block, block + offset};
}

typedef struct {
  nk_scheme_t scheme;
  // Invalid bytes, single-byte characters, and the first bytes of multibyte characters.
  uint8_t others[4];
  size_t other_count;
} word_scheme_t;

static const word_scheme_t SCHEMES[] = {
  {NK_SCHEME_UTF_8, {0x80, 0xC3, 0xE3, 0xFF}, 4},
  {NK_SCHEME_SHIFT_JIS, {0x80, 0x82, 0xA1, 0xFD}, 4},
  {NK_SCHEME_EUC_JP, {0x80, 0xA4, 0x8E, 0x8F}, 4},
};

typedef struct {
  size_t offsets[MAX_LEN + 1];
  size_t count;
  size_t first_invalid;
  bool seven_bit;
} walk_t;

static void walk(nk_scheme_t s, const uint8_t* p, size_t n, walk_t* out) {
  out->count = 0;
  out->first_invalid = n;
  out->seven_bit = true;
  for (size_t i = 0; i < n;) {
    nk_char_t r = nk_scheme_next(s, p + i, n - i);
    out->offsets[out->count++] = i;
    if (r.status != NK_CHAR_VALID && out->first_invalid == n) {
      out->first_invalid = i;
    }
    out->seven_bit = out->seven_bit && p[i] < 0x80;
    i += r.len;
  }
}

static void check_whole(nk_scheme_t s, const uint8_t* bytes, size_t n) {
  walk_t w;
  walk(s, bytes, n, &w);
  const char* name = test_scheme_name(s);
  const char* hex = test_hex(bytes, n);
  nk_range_kind_t kind = w.first_invalid < n ? NK_RANGE_BROKEN : w.seven_bit ? NK_RANGE_7BIT : NK_RANGE_VALID;
  for (size_t offset = 0; offset < 8; offset++) {
    placed_t in = place(bytes, n, offset);
    nk_scan_t scan = nk_scheme_scan(s, in.p, n);
    CHECK(
      scan.kind == kind && scan.first_invalid == w.first_invalid,
      "%s: %s at +%zu: scan %u %zu, expected %u %zu",
      name,
      hex,
      offset,
      (unsigned)scan.kind,
      scan.first_invalid,
      (unsigned)kind,
      w.first_invalid
    );
    CHECK_EQ(nk_scheme_count(s, in.p, n), w.count, "%s: %s at +%zu: count", name, hex, offset);
    for (size_t index = 0; index <= n + 2; index++) {
      size_t index_or_max = index == n + 2 ? SIZE_MAX : index;
      size_t expected = index_or_max < w.count ? w.offsets[index_or_max] : n;
      CHECK_EQ(
        nk_scheme_offset_of(s, in.p, n, index_or_max),
        expected,
        "%s: %s at +%zu: offset_of %zu",
        name,
        hex,
        offset,
        index_or_max
      );
    }
    free(in.block);
  }
}

static void test_ascii_runs(const void* arg) {
  const word_scheme_t* ws = arg;
  uint8_t bytes[MAX_LEN];
  for (size_t n = 0; n <= MAX_LEN; n++) {
    memset(bytes, 'a', n);
    check_whole(ws->scheme, bytes, n);
    for (size_t i = 0; i < n; i++) {
      for (size_t a = 0; a < ws->other_count; a++) {
        memset(bytes, 'a', n);
        bytes[i] = ws->others[a];
        check_whole(ws->scheme, bytes, n);
      }
    }
    for (size_t i = 0; i < n; i++) {
      for (size_t j = i + 1; j < n; j++) {
        for (size_t a = 0; a < ws->other_count; a++) {
          for (size_t b = 0; b < ws->other_count; b++) {
            memset(bytes, 'a', n);
            bytes[i] = ws->others[a];
            bytes[j] = ws->others[b];
            check_whole(ws->scheme, bytes, n);
          }
        }
      }
    }
  }
}

void word_paths_register(test_add_fn_t add) {
  char name[96];
  for (size_t i = 0; i < sizeof(SCHEMES) / sizeof(SCHEMES[0]); i++) {
    snprintf(name, sizeof(name), "word_paths/ascii_runs/%s", test_scheme_name(SCHEMES[i].scheme));
    add(name, test_ascii_runs, &SCHEMES[i]);
  }
}
