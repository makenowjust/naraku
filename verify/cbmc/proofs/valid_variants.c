/**
 * Proof of `nk_scheme_count_valid` and `nk_scheme_offset_of_valid` of UTF-8
 * (which read the lead bytes without `nk_scheme_next`), for every index and
 * every content of the bytes up to `PROOF_BOUND` bytes: on valid bytes, they
 * agree with the forward scan with `nk_scheme_next`; on broken bytes, they are
 * at most the number of bytes.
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

  size_t count_valid = nk_scheme_count_valid(PROOF_SCHEME, p, n);
  size_t offset_valid = nk_scheme_offset_of_valid(PROOF_SCHEME, p, n, index);
  if (w.first_invalid == n) {
    PROOF_ASSERT(count_valid == w.count, "the count of valid bytes is the number of the characters");
    PROOF_ASSERT(offset_valid == expected, "the offset in valid bytes is the one of the character of the index");
  } else {
    PROOF_ASSERT(count_valid <= n, "the count of broken bytes is at most the number of bytes");
    PROOF_ASSERT(offset_valid <= n, "the offset in broken bytes is at most the number of bytes");
  }
}
