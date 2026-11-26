/**
 * Proof of `nk_scheme_count` and `nk_scheme_count_valid`, for every content of
 * the bytes up to `PROOF_BOUND` bytes: `nk_scheme_count` is the number of the
 * characters of the forward scan with `nk_scheme_next` (an invalid unit is one
 * character), and `nk_scheme_count_valid` agrees with it on valid bytes (and
 * is at most the number of bytes on broken bytes).
 */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);

  proof_walk_t w;
  proof_walk(p, n, &w);

  PROOF_ASSERT(nk_scheme_count(PROOF_SCHEME, p, n) == w.count, "the count is the number of the characters");
  size_t count_valid = nk_scheme_count_valid(PROOF_SCHEME, p, n);
  if (w.first_invalid == n) {
    PROOF_ASSERT(count_valid == w.count, "the count of valid bytes is the number of the characters");
  } else {
    PROOF_ASSERT(count_valid <= n, "the count of broken bytes is at most the number of bytes");
  }
}
