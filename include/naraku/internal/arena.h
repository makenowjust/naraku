/**
 * @file naraku/internal/arena.h
 */

#ifndef NARAKU_INTERNAL_ARENA_H
#define NARAKU_INTERNAL_ARENA_H

#include <naraku/arena.h>
#include <naraku/error.h>

#include <stdbool.h>
#include <stddef.h>

void ink_arena_init(nk_arena_t* arena, size_t size_limit);

nk_error_t ink_arena_alloc(nk_arena_t* arena, size_t size, void** out_ptr);

nk_error_t ink_arena_calloc(nk_arena_t* arena, size_t size, void** out_ptr);

/** `*ptr` may be `NULL` when `old_size` is `0`. */
nk_error_t ink_arena_grow(nk_arena_t* arena, void** ptr, size_t old_size, size_t new_size);

/** The old object, if copied, is put back into whichever of the two owns it. */
nk_error_t ink_arena_grow_either(nk_arena_t* arena, nk_arena_t* other, void** ptr, size_t old_size, size_t new_size);

bool ink_arena_owns(const nk_arena_t* arena, const void* ptr);

/** Returns false if `ptr` is not an object of `arena`. */
bool ink_arena_put_back(nk_arena_t* arena, void* ptr, size_t size);

nk_error_t ink_arena_dup(nk_arena_t* arena, const void* src, size_t size, void** out_ptr);

void ink_arena_free(nk_arena_t* arena);

typedef struct {
  ink_arena_chunk_t* head;
  size_t used;
  size_t last;
  size_t free_count;
  size_t free_floor;
  ink_arena_borrowed_t* borrowed;
  unsigned long long fresh_classes;
} ink_arena_mark_t;

ink_arena_mark_t ink_arena_mark(nk_arena_t* arena);

/** `mark` must be the innermost of the marks not released. */
void ink_arena_release(nk_arena_t* arena, ink_arena_mark_t mark);

#endif  // NARAKU_INTERNAL_ARENA_H
