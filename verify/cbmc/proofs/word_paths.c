/**
 * Proof of `ascii_prefix`, which reads 8 bytes at a time. The words are read
 * with memcpy without aligning the start, so the result does not depend on the
 * address of the bytes.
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
