/**
 * Proof of `nk_scheme_scan`, for every content of the bytes up to
 * `PROOF_BOUND` bytes and every `nk_scheme_next` that satisfies its contract
 * (proof_next_contract.h): the result agrees with the forward scan with
 * `nk_scheme_next` (the first invalid or incomplete character, and 7-bit when
 * all bytes are ASCII in an ASCII-compatible scheme).
 */

// proof: replace calls nk_scheme_next with proof_next_by_contract
// proof: replace calls ascii_prefix with proof_ascii_prefix_by_contract

#include "proof_next_contract.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);
  proof_next_choose(p, n);

  nk_scan_t r = nk_scheme_scan(PROOF_SCHEME, p, n);

  proof_walk_t w;
  proof_walk(p, n, &w);
  bool ascii = true;
  for (size_t i = 0; i < n; i++) {
    ascii = ascii && p[i] < 0x80;
  }

  PROOF_ASSERT(r.first_invalid == w.first_invalid, "the first invalid offset is the one of the forward scan");
  if (w.first_invalid < n) {
    PROOF_ASSERT(r.kind == NK_RANGE_BROKEN, "bytes with an invalid character are broken");
  } else if (ascii && proof_has_flag(NK_SCHEME_FLAG_ASCII_COMPATIBLE)) {
    PROOF_ASSERT(r.kind == NK_RANGE_7BIT, "ASCII bytes of an ASCII-compatible scheme are 7-bit");
  } else {
    PROOF_ASSERT(r.kind == NK_RANGE_VALID, "the other valid bytes are valid");
  }
}
