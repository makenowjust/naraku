/**
 * Proof of `nk_scheme_offset_of_valid` of UTF-8 (which skips 8 bytes at a time
 * while they surely contain at most `index` characters), for every index and
 * every content of the bytes up to `PROOF_BOUND` bytes that is a sequence of
 * UTF-8 sequences by their first bytes (a first byte of width w and w - 1
 * continuation bytes; every valid UTF-8 string is one): the offset is the one
 * of the first byte of the index, or the number of bytes.
 *
 * With the proof of offset_of (on valid bytes, nk_scheme_offset_of_valid
 * agrees with the forward scan), this covers the skip of more than one word.
 */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);
  size_t index = nondet_size_t();

  // The sequences by their first bytes, and the offset of the one of the index.
  size_t expected = n;
  size_t count = 0;
  size_t i = 0;
  while (i < n) {
    int8_t width = nk_scheme_utf_8_width[p[i]];
    __CPROVER_assume(width >= 1 && (size_t)width <= n - i);
    for (size_t k = 1; k < (size_t)width; k++) {
      __CPROVER_assume((p[i + k] & 0xC0) == 0x80);
    }
    if (count == index) {
      expected = i;
    }
    count++;
    i += (size_t)width;
  }

  PROOF_ASSERT(
    nk_scheme_offset_of_valid(NK_SCHEME_UTF_8, p, n, index) == expected,
    "the offset is the one of the first byte of the index, or the number of bytes"
  );
}
