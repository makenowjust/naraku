/**
 * Proof of `nk_scheme_char_head_inline`, for every position and every content
 * of the bytes up to `PROOF_BOUND` bytes: it returns the head of
 * `nk_scheme_char_head`.
 */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);
  size_t pos = nondet_size_t();
  __CPROVER_assume(pos <= n);

  PROOF_ASSERT(
    nk_scheme_char_head_inline(PROOF_SCHEME, p, n, pos) == nk_scheme_char_head(PROOF_SCHEME, p, n, pos),
    "the inline head is the head of nk_scheme_char_head"
  );
}
