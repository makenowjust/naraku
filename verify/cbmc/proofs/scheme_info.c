/**
 * Proof of `nk_scheme_info` and `nk_scheme_can_be_non_first_byte`, for every
 * byte and every valid character up to the maximum length:
 *
 * - the lengths are consistent, and the scheme is implemented;
 * - a byte is in the set of the single-byte characters iff it is a valid
 *   character of 1 byte by itself;
 * - every byte after the first byte of a valid character can be a non-first
 *   byte (so a backward search may skip the bytes that cannot be one).
 */

#include "proof_common.h"

void harness(void) {
  const nk_scheme_info_t* info = proof_info();
  PROOF_ASSERT(
    info->min_len >= 1 && info->min_len <= info->max_len && info->max_len <= NK_SCHEME_MAX_CHAR_LEN,
    "the minimum and the maximum lengths are consistent"
  );
  PROOF_ASSERT(!proof_has_flag(NK_SCHEME_FLAG_UNIMPLEMENTED), "the scheme is implemented");

  uint8_t b = nondet_uint8_t();
  nk_char_t single = nk_scheme_next(PROOF_SCHEME, &b, 1);
  PROOF_ASSERT(
    nk_scheme_info_is_single_byte_char(info, b) == (single.status == NK_CHAR_VALID && single.len == 1),
    "a byte is a single-byte character iff it is a valid character by itself"
  );

  size_t len = nondet_size_t();
  __CPROVER_assume(len >= 1 && len <= info->max_len);
  uint8_t* p = proof_bytes(len);
  nk_char_t r = nk_scheme_next(PROOF_SCHEME, p, len);
  size_t i = nondet_size_t();
  __CPROVER_assume(i >= 1 && i < len);
  if (r.status == NK_CHAR_VALID && r.len == len) {
    PROOF_ASSERT(
      nk_scheme_can_be_non_first_byte(PROOF_SCHEME, p[i]),
      "a byte after the first byte of a valid character can be a non-first byte"
    );
  }
}
