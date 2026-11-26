/**
 * Proof of `nk_scheme_offset_of` (and of `nk_scheme_offset_of_valid` outside
 * UTF-8, where it is `nk_scheme_offset_of`), for every index, every content of
 * the bytes up to `PROOF_BOUND` bytes and every `nk_scheme_next` that
 * satisfies its contract (proof_next_contract.h): the offset is the one of
 * the character of the index in the forward scan with `nk_scheme_next`, or the
 * number of bytes beyond the last character.
 *
 * `nk_scheme_offset_of_valid` of UTF-8 skips the lead bytes without
 * `nk_scheme_next`: see valid_variants.c and offset_of_valid_words.c.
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

  PROOF_ASSERT(
    nk_scheme_offset_of(PROOF_SCHEME, p, n, index) == expected,
    "the offset is the one of the character of the index, or the number of bytes"
  );
  if (PROOF_SCHEME != NK_SCHEME_UTF_8) {
    PROOF_ASSERT(
      nk_scheme_offset_of_valid(PROOF_SCHEME, p, n, index) == expected,
      "the offset of nk_scheme_offset_of_valid is the same"
    );
  }
}
