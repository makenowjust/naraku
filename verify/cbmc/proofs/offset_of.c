/**
 * Proof of `nk_scheme_offset_of` and `nk_scheme_offset_of_valid`, for every
 * index and every content of the bytes up to `PROOF_BOUND` bytes:
 * `nk_scheme_offset_of` is the offset of the character of the index in the
 * forward scan with `nk_scheme_next`, or the number of bytes beyond the last
 * character, and `nk_scheme_offset_of_valid` agrees with it on valid bytes (and
 * is at most the number of bytes on broken bytes).
 */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);
  size_t index = nondet_size_t();

  proof_walk_t w;
  proof_walk(p, n, &w);
  size_t expected = index < w.count ? w.offsets[index] : n;

  PROOF_ASSERT(
    nk_scheme_offset_of(PROOF_SCHEME, p, n, index) == expected,
    "the offset is the one of the character of the index, or the number of bytes"
  );
  size_t offset_valid = nk_scheme_offset_of_valid(PROOF_SCHEME, p, n, index);
  if (w.first_invalid == n) {
    PROOF_ASSERT(offset_valid == expected, "the offset in valid bytes is the one of the character of the index");
  } else {
    PROOF_ASSERT(offset_valid <= n, "the offset in broken bytes is at most the number of bytes");
  }
}
