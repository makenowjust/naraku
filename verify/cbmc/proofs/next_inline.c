/**
 * Proof of `nk_scheme_next_inline` (and, for UTF-8, of
 * `nk_scheme_utf_8_next_inline` and `nk_scheme_utf_8_length_inline`): the
 * inline functions return the same result as `nk_scheme_next`, for every
 * length `n >= 1` and every content of the bytes.
 *
 * As in the proof of `nk_scheme_next`, only the first `min(n, lookahead)`
 * bytes exist as an object, so the inline functions read nothing else.
 */

#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n >= 1);
  size_t window = proof_min(n, proof_lookahead());
  uint8_t* p = proof_bytes(window);

  nk_char_t slow = nk_scheme_next(PROOF_SCHEME, p, n);
  PROOF_ASSERT(
    proof_char_equal(nk_scheme_next_inline(PROOF_SCHEME, p, n), slow),
    "nk_scheme_next_inline returns the result of nk_scheme_next"
  );

  if (PROOF_SCHEME == NK_SCHEME_UTF_8) {
    PROOF_ASSERT(
      proof_char_equal(nk_scheme_utf_8_next_inline(p, n), slow),
      "nk_scheme_utf_8_next_inline returns the result of nk_scheme_next"
    );
    int len = nk_scheme_utf_8_length_inline(p, n);
    int expected = slow.status == NK_CHAR_VALID ? slow.len : slow.status == NK_CHAR_INVALID ? 0 : -(int)slow.missing;
    PROOF_ASSERT(
      len == expected,
      "nk_scheme_utf_8_length_inline returns the length, 0 for an invalid character, or minus the missing bytes"
    );
  }
}
