/** Proof of `nk_scheme_invalid_span`, for every length `n >= 1`. */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n >= 1);
  size_t window = proof_min(n, proof_lookahead());
  uint8_t* p = proof_bytes(window);

  size_t span = nk_scheme_invalid_span(PROOF_SCHEME, p, n);
  nk_char_t c = nk_scheme_next(PROOF_SCHEME, p, n);

  if (c.status == NK_CHAR_VALID) {
    PROOF_ASSERT(span == 0, "a valid character has no invalid subpart");
    return;
  }
  PROOF_ASSERT(span >= c.len && span <= n, "the invalid subpart is at least the minimal unit and at most the bytes");
  PROOF_ASSERT(span <= proof_info()->max_len, "the invalid subpart is at most the maximum length of a character");
  if (c.status == NK_CHAR_INCOMPLETE) {
    PROOF_ASSERT(span == n, "an incomplete character at the end is one invalid subpart");
  }
  PROOF_ASSERT(
    span == c.len || nk_scheme_next(PROOF_SCHEME, p, span).status == NK_CHAR_INCOMPLETE,
    "the invalid subpart is the minimal unit or the start of a character"
  );
  size_t k = nondet_size_t();
  if (k > span && k <= n) {
    PROOF_ASSERT(
      nk_scheme_next(PROOF_SCHEME, p, k).status != NK_CHAR_INCOMPLETE,
      "no longer prefix is the start of a character"
    );
  }
}
