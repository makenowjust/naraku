/** Proof of `nk_scheme_length_inline`, for every length `n >= 1`. */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n >= 1);
  size_t window = proof_min(n, proof_lookahead());
  uint8_t* p = proof_bytes(window);

  nk_char_t r = nk_scheme_next(PROOF_SCHEME, p, n);
  int expected = r.status == NK_CHAR_VALID ? r.len : r.status == NK_CHAR_INVALID ? 0 : -(int)r.missing;
  PROOF_ASSERT(
    nk_scheme_length_inline(PROOF_SCHEME, p, n) == expected,
    "the length is the one of nk_scheme_next, 0 for an invalid unit, or minus the missing bytes"
  );
}
