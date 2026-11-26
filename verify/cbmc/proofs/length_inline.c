/**
 * Proof of `nk_scheme_length_inline`, for every length `n >= 1` of the
 * remaining bytes and every content of the bytes: it agrees with
 * `nk_scheme_next` (the length of a valid character, 0 for an invalid unit,
 * and minus the number of the missing bytes for an incomplete character).
 *
 * As in the proof of `nk_scheme_next`, only the first `min(n, lookahead)`
 * bytes exist as an object, so the function reads nothing else.
 */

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
