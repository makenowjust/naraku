/**
 * The contract of `nk_scheme_next`, which next_contract proves. Unlike
 * `--replace-call-with-contract`, every call at a position gets the same
 * result, so that a harness can compare the walk of the function with its own.
 */

#ifndef PROOF_NEXT_CONTRACT_H
#define PROOF_NEXT_CONTRACT_H

#include "proof_common.h"

/** Requires `n >= 1`. */
static inline bool proof_next_contract(nk_char_t r, const uint8_t* p, size_t n) {
  const nk_scheme_info_t* info = proof_info();
  bool holds = r.len >= 1 && r.len <= n && r.len <= info->max_len && r.status <= NK_CHAR_INCOMPLETE;
  if (r.status == NK_CHAR_VALID) {
    holds = holds && r.len >= info->min_len;
    if (proof_has_flag(NK_SCHEME_FLAG_FIXED_WIDTH)) {
      holds = holds && r.len == info->min_len;
    }
  } else {
    holds = holds && r.len == proof_min(n, info->min_len);
  }
  if (r.status == NK_CHAR_INCOMPLETE) {
    holds = holds && n < info->max_len;
  }
  if (proof_has_flag(NK_SCHEME_FLAG_ASCII_COMPATIBLE) && p[0] < 0x80) {
    holds = holds && r.status == NK_CHAR_VALID && r.len == 1;
  }
  return holds;
}

static const uint8_t* proof_next_bytes;
static size_t proof_next_size;
static nk_char_t proof_next_results[PROOF_BOUND];
static size_t proof_ascii_runs[PROOF_BOUND + 1];

nk_char_t nondet_nk_char_t(void);

static inline void proof_next_choose(const uint8_t* p, size_t n) {
  proof_next_bytes = p;
  proof_next_size = n;
  for (size_t i = 0; i < n; i++) {
    proof_next_results[i] = nondet_nk_char_t();
    __CPROVER_assume(proof_next_contract(proof_next_results[i], p + i, n - i));
  }
  proof_ascii_runs[n] = 0;
  for (size_t i = n; i > 0; i--) {
    proof_ascii_runs[i - 1] = p[i - 1] < 0x80 ? proof_ascii_runs[i] + 1 : 0;
  }
}

nk_char_t proof_next_by_contract(nk_scheme_t s, const uint8_t* p, size_t n) {
  PROOF_ASSERT(s == PROOF_SCHEME, "nk_scheme_next is called with the scheme");
  PROOF_ASSERT(
    __CPROVER_same_object(p, proof_next_bytes) && p >= proof_next_bytes && p < proof_next_bytes + proof_next_size &&
      n == proof_next_size - (size_t)(p - proof_next_bytes),
    "nk_scheme_next is called at a position of the bytes with the rest of the bytes"
  );
  return proof_next_results[p - proof_next_bytes];
}

/** Replaces `ascii_prefix`; word_paths proves that they agree. */
size_t proof_ascii_prefix_by_contract(const uint8_t* p, size_t n) {
  PROOF_ASSERT(
    __CPROVER_same_object(p, proof_next_bytes) && p >= proof_next_bytes && p <= proof_next_bytes + proof_next_size &&
      n <= proof_next_size - (size_t)(p - proof_next_bytes),
    "ascii_prefix is called within the bytes"
  );
  size_t run = proof_ascii_runs[p - proof_next_bytes];
  return run < n ? run : n;
}

#endif  // PROOF_NEXT_CONTRACT_H
