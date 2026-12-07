/**
 * The scheme API (`naraku/scheme.h`) on any bytes, longer than the bounds of
 * the proofs with CBMC (`verify/cbmc`), with the checks of
 * `test_check_scheme_sequence` (test/c/scheme_invariants.c): the steps of
 * `nk_scheme_next` against `count`, `offset_of`, `scan` (the paths of 8 bytes
 * at a time), the inline variants, `invalid_span` at each step, the encoding
 * of the codes of the valid characters back to their bytes, and `char_head`
 * (cached and inline) against the head by the definition of the scheme; and
 * `char_head_cached` with a cache of little storage asked in a random order,
 * and the encoding of a code.
 *
 * The input:
 *
 * - byte 0: the scheme (`nk_scheme_t`, modulo the number of the schemes);
 * - byte 1: bits 0..2, the offset of the bytes from the alignment of words;
 *   bits 3..7 (`r`), the number of the copies of the data (`1 + r * r`), for
 *   long runs from a short input;
 * - byte 2: the words of storage of the small cache (0..3);
 * - bytes 3..6: a code to encode (big endian), also the seed of the order of
 *   the questions to the small cache;
 * - the rest: the data. The bytes (the copies of the data) are cut at 1024.
 */

#include "../fuzz_support.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_BYTES 1024

static void check_encode(nk_scheme_t s, uint32_t code) {
  const nk_scheme_info_t* info = nk_scheme_info(s);
  const char* name = test_scheme_name(s);
  bool valid = test_codes_contain(test_valid_codes(s), code);
  uint8_t buf[NK_SCHEME_MAX_CHAR_LEN + 1];
  memset(buf, 0xA5, sizeof(buf));
  nk_encode_t e = nk_scheme_encode(s, code, buf, NK_SCHEME_MAX_CHAR_LEN);
  nk_encode_t size_only = nk_scheme_encode(s, code, NULL, 0);
  CHECK(
    size_only.status == e.status && size_only.written == e.written,
    "%s: %X: encode without a buffer: status %u, length %u",
    name,
    code,
    size_only.status,
    size_only.written
  );
  if (!valid) {
    CHECK(e.status != NK_ENCODE_OK && e.written == 0, "%s: %X is not valid, but encodes: %u", name, code, e.status);
    CHECK(buf[0] == 0xA5, "%s: %X: written on a failure", name, code);
    if (info->flags & NK_SCHEME_FLAG_UNICODE_CODES) {
      CHECK(
        (e.status == NK_ENCODE_OUT_OF_RANGE) == (code > 0x10FFFF),
        "%s: %X: status %u (out of range iff above U+10FFFF)",
        name,
        code,
        e.status
      );
    }
    return;
  }
  if (!CHECK(e.status == NK_ENCODE_OK, "%s: %X does not encode: %u", name, code, e.status)) {
    return;
  }
  CHECK(e.written >= info->min_len && e.written <= info->max_len, "%s: %X: length %u", name, code, e.written);
  CHECK(buf[e.written] == 0xA5, "%s: %X: written beyond the length", name, code);
  uint8_t* exact = fuzz_copy(buf, e.written, 0);
  nk_char_t r = nk_scheme_next(s, exact, e.written);
  CHECK(
    r.status == NK_CHAR_VALID && r.len == e.written && r.code == code,
    "%s: %X: %s reads as %X (status %u, len %u)",
    name,
    code,
    test_hex(buf, e.written),
    r.code,
    r.status,
    r.len
  );
  fuzz_free_copy(exact, 0);
  uint8_t small[NK_SCHEME_MAX_CHAR_LEN];
  memset(small, 0x5A, sizeof(small));
  nk_encode_t no_room = nk_scheme_encode(s, code, small, (size_t)e.written - 1);
  CHECK(no_room.status == NK_ENCODE_NO_ROOM && no_room.written == 0, "%s: %X: no room", name, code);
  for (size_t k = 0; k < sizeof(small); k++) {
    CHECK(small[k] == 0x5A, "%s: %X: written with no room", name, code);
  }
}

// `char_head_cached` with `words` words of storage (less than the bytes need),
// asked in a random order, gives the heads of `char_head`.
static void check_small_cache(nk_scheme_t s, const uint8_t* p, size_t n, size_t words, uint64_t seed) {
  uint64_t bits[3];
  memset(bits, 0, sizeof(bits));
  nk_head_cache_t cache;
  nk_head_cache_init(&cache, words > 0 ? bits : NULL, words);
  test_rng_t rng = test_rng_new(seed);
  for (size_t i = 0; i <= n && i < 256; i++) {
    size_t pos = test_rng_below(&rng, (uint32_t)n + 1);
    size_t expected = nk_scheme_char_head(s, p, n, pos);
    size_t head = nk_scheme_char_head_cached(s, p, n, pos, &cache);
    if (!CHECK_EQ(head, expected, "%s: char_head_cached at %zu with %zu words", test_scheme_name(s), pos, words)) {
      break;
    }
  }
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  fuzz_input_t in = fuzz_input(data, size);
  nk_scheme_t s = fuzz_scheme(&in);
  uint8_t options = fuzz_byte(&in);
  size_t offset = options & 7;
  size_t copies = 1 + (size_t)(options >> 3) * (options >> 3);
  size_t words = fuzz_below(&in, 4);
  uint32_t code = fuzz_u32(&in);
  size_t n;
  const uint8_t* rest = fuzz_rest(&in, MAX_BYTES, &n);

  fuzz_begin();
  check_encode(s, code);
  size_t total = n * copies < MAX_BYTES ? n * copies : MAX_BYTES;
  uint8_t* joined = test_xmalloc(total + 1);
  for (size_t i = 0; i < total; i++) {
    joined[i] = rest[i % n];
  }
  uint8_t* bytes = fuzz_copy(joined, total, offset);
  free(joined);
  test_check_scheme_sequence(s, bytes, total);
  check_small_cache(s, bytes, total, words, code);
  fuzz_free_copy(bytes, offset);
  fuzz_end(test_scheme_name(s));
  return 0;
}
