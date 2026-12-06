/**
 * Proof of `nk_scheme_count`, for every content of the bytes up to
 * `PROOF_BOUND` bytes and every `nk_scheme_next` that satisfies its contract
 * (proof_next_contract.h): the count is the number of the characters of the
 * forward scan with `nk_scheme_next` (an invalid unit is one character).
 */

// proof: replace calls nk_scheme_next with proof_next_by_contract
// proof: replace calls ascii_prefix with proof_ascii_prefix_by_contract

#include "proof_next_contract.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);
  proof_next_choose(p, n);

  proof_walk_t w;
  proof_walk(p, n, &w);

  size_t count = nk_scheme_count(PROOF_SCHEME, p, n);
  PROOF_ASSERT(count == w.count, "the count is the number of the characters");
}
