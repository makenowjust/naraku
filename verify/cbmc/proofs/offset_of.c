/**
 * Proof of `nk_scheme_offset_of`, for every index, every content of the bytes
 * up to `PROOF_BOUND` bytes and every `nk_scheme_next` that satisfies its
 * contract (proof_next_contract.h): the offset is the one of the character of
 * the index in the forward scan with `nk_scheme_next`, or the number of bytes
 * beyond the last character.
 */

// proof: replace calls nk_scheme_next with proof_next_by_contract
// proof: replace calls ascii_prefix with proof_ascii_prefix_by_contract

#include "proof_next_contract.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);
  proof_next_choose(p, n);
  size_t index = nondet_size_t();

  proof_walk_t w;
  proof_walk(p, n, &w);
  size_t expected = index < w.count ? w.offsets[index] : n;

  size_t offset = nk_scheme_offset_of(PROOF_SCHEME, p, n, index);
  PROOF_ASSERT(offset == expected, "the offset is the one of the character of the index, or the number of bytes");
}
