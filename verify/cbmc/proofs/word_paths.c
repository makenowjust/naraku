/**
 * Proof of the paths that read 8 bytes at a time (`ascii_prefix` and
 * `utf_8_lead_bytes`, static in src/encoding/scheme/sequence.c, and `nk_scheme_count_valid` of
 * UTF-8 on them), for every content of the bytes up to `PROOF_BOUND` bytes, so
 * that the loop over the words runs more than once and every number of the
 * bytes after the last word is reached:
 *
 * - `ascii_prefix` returns the length of the longest prefix of ASCII bytes;
 * - `utf_8_lead_bytes` and `nk_scheme_count_valid` of UTF-8 return the number
 *   of the bytes that are not continuation bytes (for any bytes).
 *
 * The words are read with memcpy, without aligning the start, so the result
 * does not depend on the address of the bytes.
 */

#include "../sources/scheme.c"
#include "proof_common.h"

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);

  size_t ascii = ascii_prefix(p, n);
  PROOF_ASSERT(ascii <= n, "the ASCII prefix is at most the bytes");
  PROOF_ASSERT(ascii == n || p[ascii] >= 0x80, "the ASCII prefix ends at the end or at a non-ASCII byte");
  size_t j = nondet_size_t();
  if (j < ascii) {
    PROOF_ASSERT(p[j] < 0x80, "the bytes of the ASCII prefix are ASCII");
  }

  size_t lead = 0;
  for (size_t i = 0; i < n; i++) {
    lead += (p[i] & 0xC0) != 0x80;
  }
  PROOF_ASSERT(utf_8_lead_bytes(p, n) == lead, "utf_8_lead_bytes counts the bytes that are not continuation bytes");
  PROOF_ASSERT(
    nk_scheme_count_valid(NK_SCHEME_UTF_8, p, n) == lead,
    "nk_scheme_count_valid of UTF-8 counts the bytes that are not continuation bytes"
  );
}
