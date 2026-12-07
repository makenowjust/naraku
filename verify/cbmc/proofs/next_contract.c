/** Proof that `nk_scheme_next` satisfies its contract, for every length `n >= 1`. */

#include "proof_next_contract.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n >= 1);
  size_t window = proof_min(n, proof_lookahead());
  uint8_t* p = proof_bytes(window);

  PROOF_ASSERT(proof_next_contract(nk_scheme_next(PROOF_SCHEME, p, n), p, n), "nk_scheme_next satisfies its contract");
}
