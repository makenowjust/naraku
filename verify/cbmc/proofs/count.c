/**
 * Proof of `nk_scheme_count` (and of `nk_scheme_count_valid` outside UTF-8,
 * which returns `nk_scheme_count`), for every content of the bytes up to
 * `PROOF_BOUND` bytes and every `nk_scheme_next` that satisfies its contract
 * (proof_next_contract.h): the count is the number of the characters of the
 * forward scan with `nk_scheme_next` (an invalid unit is one character).
 *
 * `nk_scheme_count_valid` of UTF-8 counts the lead bytes without
 * `nk_scheme_next`: see valid_variants.c and word_paths.c.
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

  // Outside UTF-8, nk_scheme_count_valid returns nk_scheme_count with the same
  // arguments: calling it proves both (two calls would double the time of the
  // proof).
  size_t count =
    PROOF_SCHEME == NK_SCHEME_UTF_8 ? nk_scheme_count(PROOF_SCHEME, p, n) : nk_scheme_count_valid(PROOF_SCHEME, p, n);
  PROOF_ASSERT(count == w.count, "the count is the number of the characters");
}
