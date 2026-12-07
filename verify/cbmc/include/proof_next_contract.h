/**
 * The contract of `nk_scheme_next`, for the proofs of the functions that walk
 * the whole bytes with it. Their calls of `nk_scheme_next` are replaced with
 * `proof_next_by_contract`, which returns an arbitrary result that satisfies
 * the contract, the same one for every call at a position; the proof of
 * next_contract shows that `nk_scheme_next` satisfies it.
 *
 * `--replace-call-with-contract` of CBMC would give each call its own result,
 * and the harness could not compare the walk of the function with its own.
 */

#ifndef PROOF_NEXT_CONTRACT_H
#define PROOF_NEXT_CONTRACT_H

#include "proof_common.h"

/**
 * The contract: what the proofs of the whole bytes assume of
 * `nk_scheme_next(PROOF_SCHEME, p, n)` with `n >= 1`.
 */
static inline bool proof_next_contract(nk_char_t r, const uint8_t* p, size_t n) {
  const nk_scheme_info_t* info = proof_info();
  // The advance is at least 1, at most the rest and at most a character.
  bool holds = r.len >= 1 && r.len <= n && r.len <= info->max_len && r.status <= NK_CHAR_INCOMPLETE;
  if (r.status == NK_CHAR_VALID) {
    // A valid character is at least the minimum length.
    holds = holds && r.len >= info->min_len;
    if (proof_has_flag(NK_SCHEME_FLAG_FIXED_WIDTH)) {
      holds = holds && r.len == info->min_len;
    }
  } else {
    // An invalid or incomplete character advances by the minimal unit.
    holds = holds && r.len == proof_min(n, info->min_len);
  }
  if (r.status == NK_CHAR_INCOMPLETE) {
    // An incomplete character is cut off by the end, before the maximum length.
    holds = holds && n < info->max_len;
  }
  if (proof_has_flag(NK_SCHEME_FLAG_ASCII_COMPATIBLE) && p[0] < 0x80) {
    // An ASCII byte is a character by itself.
    holds = holds && r.status == NK_CHAR_VALID && r.len == 1;
  }
  return holds;
}

/** The bytes of the harness and the result of `nk_scheme_next` at each position. */
static const uint8_t* proof_next_bytes;
static size_t proof_next_size;
static nk_char_t proof_next_results[PROOF_BOUND];
/** The number of the ASCII bytes from each position. */
static size_t proof_ascii_runs[PROOF_BOUND + 1];

nk_char_t nondet_nk_char_t(void);

/**
 * Chooses the results of `nk_scheme_next` at the positions of `p[0..n)`, and
 * counts the runs of ASCII bytes.
 */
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

/** Replaces `nk_scheme_next`. */
nk_char_t proof_next_by_contract(nk_scheme_t s, const uint8_t* p, size_t n) {
  PROOF_ASSERT(s == PROOF_SCHEME, "nk_scheme_next is called with the scheme");
  PROOF_ASSERT(
    __CPROVER_same_object(p, proof_next_bytes) && p >= proof_next_bytes && p < proof_next_bytes + proof_next_size &&
      n == proof_next_size - (size_t)(p - proof_next_bytes),
    "nk_scheme_next is called at a position of the bytes with the rest of the bytes"
  );
  return proof_next_results[p - proof_next_bytes];
}

/**
 * Replaces `ascii_prefix`, which reads 8 bytes at a time, with the runs that
 * `proof_next_choose` counts a byte at a time; the proof of word_paths shows
 * that they agree.
 */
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
