#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_nfa.h>

#include <string.h>

nk_error_t ink_program_make_cache(const nk_program_t* prog) {
  ink_program_cache_t* cache = NARAKU_XMALLOC(sizeof(ink_program_cache_t));
  if (cache == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  memset(cache, 0, sizeof(*cache));
  // The rows of the transitions are counted in 32 bits.
  size_t dfa_limit = prog->max_dfa_cache_size < UINT32_MAX ? prog->max_dfa_cache_size : UINT32_MAX;
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    cache->dfas[r].limit = dfa_limit;
  }
  cache->classes.limit = prog->max_pike_cache_size;
  ((nk_program_t*)(uintptr_t)prog)->cache = cache;
  return NK_SUCCESS;
}

void ink_program_cache_free(ink_program_cache_t* cache) {
  if (cache == NULL) {
    return;
  }
  for (size_t r = 0; r < INK_DFA_ROLES; r++) {
    ink_dfa_free(&cache->dfas[r]);
  }
  ink_pike_classes_free(&cache->classes);
  NARAKU_XFREE_SIZED(cache, sizeof(ink_program_cache_t));
}
