/**
 * Proof of `nk_scheme_next_valid`, for every length `n >= 1` and every content
 * of the bytes: it reads nothing beyond the window that decides the character
 * (see the proof of `nk_scheme_next`), also for invalid bytes, and for a valid
 * character it returns the code and the length of `nk_scheme_next`.
 */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n >= 1);
  size_t window = proof_min(n, proof_lookahead());
  uint8_t* p = proof_bytes(window);

  size_t len;
  uint32_t code = nk_scheme_next_valid(PROOF_SCHEME, p, n, &len);
  nk_char_t r = nk_scheme_next(PROOF_SCHEME, p, n);
  PROOF_ASSERT(len >= 1 && len <= n, "the length is at least 1 and at most the remaining bytes");
  if (r.status == NK_CHAR_VALID) {
    PROOF_ASSERT(code == r.code && len == r.len, "a valid character has the code and the length of nk_scheme_next");
  }
}
