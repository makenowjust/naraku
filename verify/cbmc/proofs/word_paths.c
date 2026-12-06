/**
 * Proof of the path that reads 8 bytes at a time (`ascii_prefix`, static in
 * src/encoding/scheme/sequence.c), for every content of the bytes up to
 * `PROOF_BOUND` bytes, so that the loop over the words runs more than once and
 * every number of the bytes after the last word is reached: `ascii_prefix`
 * returns the length of the longest prefix of ASCII bytes.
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
}
