/**
 * @file naraku/internal/arena.h
 */

#ifndef NARAKU_INTERNAL_ARENA_H
#define NARAKU_INTERNAL_ARENA_H

#include <naraku/arena.h>
#include <naraku/error.h>

#include <stddef.h>

// ==========================================================================
//
// src/arena.c
//
// ==========================================================================

/**
 * Initializes `arena` as empty. The total size of its chunks is limited to
 * `size_limit` bytes.
 */
void ink_arena_init(nk_arena_t* arena, size_t size_limit);

/**
 * Allocates `size` bytes from `arena`, aligned for any object. The memory is
 * not initialized.
 *
 * Returns `NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED` if a new chunk would exceed the
 * limit of the arena, and `NK_ERR_MEMORY_ALLOCATION_FAILED` if a new chunk
 * cannot be allocated.
 */
nk_error_t ink_arena_alloc(nk_arena_t* arena, size_t size, void** out_ptr);

/**
 * Allocates `size` bytes from `arena`, initialized with zeros.
 */
nk_error_t ink_arena_calloc(nk_arena_t* arena, size_t size, void** out_ptr);

/**
 * Grows the object `*ptr` of `old_size` bytes allocated from `arena` to
 * `new_size` bytes. If it is the object allocated last, it grows in place;
 * otherwise it is copied to a new object (the old one stays until the arena
 * is released). `*ptr` may be `NULL` when `old_size` is `0`.
 */
nk_error_t ink_arena_grow(nk_arena_t* arena, void** ptr, size_t old_size, size_t new_size);

/**
 * Copies `size` bytes at `src` into a new object of `arena`.
 */
nk_error_t ink_arena_dup(nk_arena_t* arena, const void* src, size_t size, void** out_ptr);

/**
 * Releases all the objects of `arena` and makes it empty.
 */
void ink_arena_free(nk_arena_t* arena);

/**
 * A point of an arena (`ink_arena_mark`), to which `ink_arena_release`
 * releases the objects allocated after it.
 */
typedef struct {
  // The chunk allocated last at the mark (`NULL` if the arena was empty).
  ink_arena_chunk_t* head;
  // The bytes in use of `head` and the offset of the object allocated last in
  // it, at the mark.
  size_t used;
  size_t last;
} ink_arena_mark_t;

/**
 * The point of `arena` after the objects allocated so far.
 */
ink_arena_mark_t ink_arena_mark(const nk_arena_t* arena);

/**
 * Releases the objects of `arena` allocated after `mark`, which was taken of
 * it: frees the chunks allocated after it, and the object allocated last
 * before it can again grow in place.
 */
void ink_arena_release(nk_arena_t* arena, ink_arena_mark_t mark);

#endif  // NARAKU_INTERNAL_ARENA_H
