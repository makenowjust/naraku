#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_nfa.h>

#include <string.h>

nk_error_t nk_program_cache_new(const nk_program_t* program, nk_program_cache_t** out_cache) {
  *out_cache = NULL;
  nk_program_cache_t* cache = NARAKU_XMALLOC(sizeof(nk_program_cache_t));
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  memset(cache, 0, sizeof(*cache));
  // The rows of the transitions are counted in 32 bits.
  cache->limit = program->max_program_cache_size < UINT32_MAX ? program->max_program_cache_size : UINT32_MAX;
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    cache->dfas[r].cache = cache;
  }
  *out_cache = cache;
  return NK_SUCCESS;
}

void nk_program_cache_free(nk_program_cache_t* cache) {
  if (cache == NULL) {
    return;
  }
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    ink_dfa_free(&cache->dfas[r]);
  }
  ink_pike_classes_free(&cache->classes);
  NARAKU_XFREE_SIZED(cache, sizeof(nk_program_cache_t));
}

static bool fits(const nk_program_cache_t* cache, size_t more) {
  return more <= cache->limit && cache->bytes <= cache->limit - more;
}

bool ink_program_cache_reserve(nk_program_cache_t* cache, const void* keep, size_t more) {
  if (fits(cache, more)) {
    return true;
  }
  size_t dropped = 0;
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    if (&cache->dfas[r] != keep) {
      dropped += ink_dfa_drop(&cache->dfas[r]);
    }
  }
  if (&cache->classes != keep) {
    dropped += ink_pike_classes_drop(&cache->classes);
  }
  if (dropped > 0) {
    cache->bytes -= dropped;
    cache->drops++;
  }
  return fits(cache, more);
}
