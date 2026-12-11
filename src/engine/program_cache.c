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
  size_t dfa_limit = program->max_dfa_cache_size < UINT32_MAX ? program->max_dfa_cache_size : UINT32_MAX;
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    cache->dfas[r].limit = dfa_limit;
  }
  cache->classes.limit = program->max_pike_cache_size;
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
