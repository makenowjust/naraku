/**
 * @file naraku/internal/arena.h
 */

#ifndef NARAKU_INTERNAL_ARENA_H
#define NARAKU_INTERNAL_ARENA_H

#include <naraku/common.h>
#include <naraku/error.h>

#include <stdbool.h>
#include <stddef.h>

typedef struct ink_arena_chunk ink_arena_chunk_t;
typedef struct ink_arena_free ink_arena_free_t;
typedef struct ink_arena_borrowed ink_arena_borrowed_t;

/** The number of the free lists of an arena: the list `k` has the objects of `2^k` bytes up to `2^(k+1)`. */
#define INK_ARENA_FREE_CLASSES 48

/** An arena: a region from which objects are allocated one by one and released all at once. */
typedef struct {
  ink_arena_chunk_t* head;
  size_t size;
  size_t size_limit;
  ink_arena_free_t* free_lists[INK_ARENA_FREE_CLASSES];
  unsigned long long free_classes;
  // The classes whose first objects may have been put back after the innermost mark.
  unsigned long long fresh_classes;
  size_t free_count;
  // The number of the objects put back before the innermost mark; `borrowed` has those allocated again after it.
  size_t free_floor;
  ink_arena_borrowed_t* borrowed;
} ink_arena_t;

void ink_arena_init(ink_arena_t* arena, size_t size_limit);

nk_error_t ink_arena_alloc(ink_arena_t* arena, size_t size, void** out_ptr);

nk_error_t ink_arena_calloc(ink_arena_t* arena, size_t size, void** out_ptr);

/** `*ptr` may be `NULL` when `old_size` is `0`. */
nk_error_t ink_arena_grow(ink_arena_t* arena, void** ptr, size_t old_size, size_t new_size);

/** The old object, if copied, is put back into whichever of the two owns it. */
nk_error_t ink_arena_grow_either(ink_arena_t* arena, ink_arena_t* other, void** ptr, size_t old_size, size_t new_size);

bool ink_arena_owns(const ink_arena_t* arena, const void* ptr);

/** Returns false if `ptr` is not an object of `arena`. */
bool ink_arena_put_back(ink_arena_t* arena, void* ptr, size_t size);

nk_error_t ink_arena_dup(ink_arena_t* arena, const void* src, size_t size, void** out_ptr);

void ink_arena_free(ink_arena_t* arena);

typedef struct {
  ink_arena_chunk_t* head;
  size_t used;
  size_t last;
  size_t free_count;
  size_t free_floor;
  ink_arena_borrowed_t* borrowed;
  unsigned long long fresh_classes;
} ink_arena_mark_t;

ink_arena_mark_t ink_arena_mark(ink_arena_t* arena);

/** `mark` must be the innermost of the marks not released. */
void ink_arena_release(ink_arena_t* arena, ink_arena_mark_t mark);

#endif  // NARAKU_INTERNAL_ARENA_H
