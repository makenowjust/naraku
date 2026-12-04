/**
 * The grapheme clusters (`nk_encoding_grapheme_next` and the questions with a
 * cache) on any bytes, with the checks of test/c/grapheme_invariants.c: the
 * boundaries of the scan forward from the start are the answers of
 * `nk_encoding_grapheme_is_boundary`, `nk_encoding_grapheme_next_boundary` and
 * `nk_encoding_grapheme_prev_boundary` at every position (without a cache,
 * with caches of enough, little and no storage, asked in order and in a
 * random order from a position in the middle); the scan from a boundary with
 * its state, the inline and the simple variants agree with it; the count is
 * the number of the clusters; the boundaries are heads of units and an invalid
 * unit is a cluster; and the boundaries are those of the characters of
 * Unicode of the units (in UTF-32). And the walk backward with
 * `nk_encoding_grapheme_prev_boundary` from the end, with a cache whose first
 * question is the end, stops at the boundaries of the scan forward.
 *
 * The input:
 *
 * - byte 0: the encoding (`test_encodings`, modulo their number);
 * - byte 1: bit 0, the mode (compat or consistent);
 * - bytes 2..9: the seed of the positions of the questions (big endian);
 * - the rest: the text, at most 512 bytes (a question without a cache may
 *   go back to the start).
 */

#include "../fuzz_support.h"

#include <stdlib.h>

#define MAX_TEXT 512

static void check_backward(const nk_encoding_t* enc, nk_charset_mode_t m, const uint8_t* p, size_t n) {
  bool* forward = test_xcalloc(n + 1, sizeof(bool));
  nk_grapheme_state_t state = NK_GRAPHEME_STATE_INIT;
  forward[0] = true;
  for (size_t i = 0; i < n;) {
    i += nk_encoding_grapheme_next(enc, m, &state, p + i, n - i);
    forward[i] = true;
  }
  uint64_t* bits = test_xmalloc((n / 64 + 1) * sizeof(uint64_t));
  nk_grapheme_cache_t cache;
  nk_grapheme_cache_init(&cache, bits, n / 64 + 1);
  size_t pos = n;
  for (size_t i = n; i-- > 0;) {
    if (forward[i]) {
      size_t prev = nk_encoding_grapheme_prev_boundary(enc, m, p, n, pos, &cache);
      if (prev != i) {
        fuzz_fail("prev_boundary from %zu is %zu, not %zu (%s)", pos, prev, i, test_hex(p, n));
      }
      pos = i;
    }
  }
  free(bits);
  free(forward);
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  const test_encoding_t* te = fuzz_encoding(&in);
  uint8_t options = fuzz_byte(&in);
  nk_charset_mode_t m = (options & 1) ? NK_CHARSET_CONSISTENT : NK_CHARSET_COMPAT;
  uint64_t seed = fuzz_u64(&in);
  size_t n;
  const uint8_t* text = fuzz_rest(&in, MAX_TEXT, &n);
  const nk_encoding_t* enc = te->encoding;

  fuzz_begin();
  charset_unit_t unit = fuzz_charset_unit(te, m);
  uint8_t* p = fuzz_copy(text, n, 0);
  const char* d = test_grapheme_disagreement(enc, m, p, n, seed);
  if (d != NULL) {
    fuzz_fail("%s: %s: %s", unit.name, test_hex(p, n), d);
  }
  test_check_grapheme_characters(unit.name, enc, m, p, n);
  check_backward(enc, m, p, n);
  fuzz_free_copy(p, 0);
  fuzz_end(unit.name);
  return 0;
}
