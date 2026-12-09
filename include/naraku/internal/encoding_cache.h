/**
 * @file naraku/internal/encoding_cache.h
 *
 * The data of the compiler that the encoding cache keeps.
 */

#ifndef NARAKU_INTERNAL_ENCODING_CACHE_H
#define NARAKU_INTERNAL_ENCODING_CACHE_H

#include <naraku/encoding.h>
#include <naraku/error.h>

#include <stddef.h>
#include <stdint.h>

/**
 * The classes of the alphabet that `ink_encoding_cache_alphabet` keeps for
 * `key`, valid until the cache is freed; none if it keeps none.
 */
nk_error_t ink_encoding_cached_alphabet(
  const nk_encoding_t* enc,
  nk_encoding_cache_t* cache,
  const uint32_t* key,
  size_t key_len,
  const uint32_t** out_classes,
  size_t* out_len
);
/** Keeps a copy of `classes` for `key`, unless the cache has those of `key`. */
nk_error_t ink_encoding_cache_alphabet(
  const nk_encoding_t* enc,
  nk_encoding_cache_t* cache,
  const uint32_t* key,
  size_t key_len,
  const uint32_t* classes,
  size_t classes_len
);

#endif  // NARAKU_INTERNAL_ENCODING_CACHE_H
