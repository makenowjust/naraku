/**
 * Proof of `nk_head_cache_init` and `nk_scheme_char_head_cached`, for every
 * content of the bytes up to `PROOF_BOUND` bytes and every two positions
 * asked one after the other (in any order), with one word of storage (64
 * offsets, more than the bytes), with no storage, and without a buffer: each
 * answer is the head of `nk_scheme_char_head`.
 *
 * The storage is a fixed array of arbitrary contents, and each case calls
 * `nk_head_cache_init` with constant arguments: CBMC 6.11 models a `memset`
 * of a symbolic length by leaving the memory unchanged on some paths, which
 * would report a cache that `nk_head_cache_init` did clear.
 */

#include "proof_common.h"

uint64_t nondet_uint64_t(void);

void harness(void) {
  size_t n = nondet_size_t();
  __CPROVER_assume(n <= PROOF_BOUND);
  uint8_t* p = proof_bounded_bytes(n);

  uint64_t storage[1] = {nondet_uint64_t()};
  nk_head_cache_t cache;
  switch (nondet_size_t()) {
    case 0:
      nk_head_cache_init(&cache, storage, 1);
      PROOF_ASSERT(storage[0] == 0 && cache.filled_to == 0, "the cache starts empty");
      break;
    case 1:
      nk_head_cache_init(&cache, storage, 0);
      break;
    default:
      nk_head_cache_init(&cache, NULL, 1);
      PROOF_ASSERT(cache.bits_cap == 0, "a cache without a buffer has no storage");
      break;
  }

  size_t first = nondet_size_t();
  __CPROVER_assume(first <= n);
  PROOF_ASSERT(
    nk_scheme_char_head_cached(PROOF_SCHEME, p, n, first, &cache) == nk_scheme_char_head(PROOF_SCHEME, p, n, first),
    "the first answer is the head of nk_scheme_char_head"
  );

  size_t second = nondet_size_t();
  __CPROVER_assume(second <= n);
  PROOF_ASSERT(
    nk_scheme_char_head_cached(PROOF_SCHEME, p, n, second, &cache) == nk_scheme_char_head(PROOF_SCHEME, p, n, second),
    "the second answer is the head of nk_scheme_char_head"
  );
}
