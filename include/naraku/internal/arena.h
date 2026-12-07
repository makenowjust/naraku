/**
 * @file naraku/internal/arena.h
 */

#ifndef NARAKU_INTERNAL_ARENA_H
#define NARAKU_INTERNAL_ARENA_H

#include <naraku/arena.h>
#include <naraku/error.h>

#include <stdbool.h>
#include <stddef.h>

// ==========================================================================
//
// src/arena.c
//
// ==========================================================================

/** The total size of its chunks is limited to `size_limit` bytes. */
void ink_arena_init(nk_arena_t* arena, size_t size_limit);

/**
 * Aligned for any object, and not initialized. An object put back is
 * allocated again if one is large enough: the first of the free list of the
 * class of `size`, or else the first of the next class that has one, whose
 * bytes after the object are put back. Returns
 * `NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED` if a new chunk would exceed the limit.
 */
nk_error_t ink_arena_alloc(nk_arena_t* arena, size_t size, void** out_ptr);

nk_error_t ink_arena_calloc(nk_arena_t* arena, size_t size, void** out_ptr);

/**
 * The object allocated last in its chunk grows in place; another is copied,
 * and the old one is put back if it is an object of `arena`. `*ptr` may be
 * `NULL` when `old_size` is `0`.
 */
nk_error_t ink_arena_grow(nk_arena_t* arena, void** ptr, size_t old_size, size_t new_size);

/**
 * `ink_arena_grow` of an object of `arena`, of `other`, or of neither: the old
 * one, if it is copied, is put back into the one of them that has it.
 */
nk_error_t ink_arena_grow_either(nk_arena_t* arena, nk_arena_t* other, void** ptr, size_t old_size, size_t new_size);

/** Whether `ptr` is in the bytes in use of a chunk of `arena`. */
bool ink_arena_owns(const nk_arena_t* arena, const void* ptr);

/**
 * Returns whether `ptr` is an object of `arena`, put back. An object smaller
 * than an entry of the free lists is not allocated again until the arena is
 * released below it.
 */
bool ink_arena_put_back(nk_arena_t* arena, void* ptr, size_t size);

nk_error_t ink_arena_dup(nk_arena_t* arena, const void* src, size_t size, void** out_ptr);

void ink_arena_free(nk_arena_t* arena);

/** A point to which `ink_arena_release` releases the objects allocated after it. */
typedef struct {
  // The chunk allocated last at the mark (`NULL` if the arena was empty).
  ink_arena_chunk_t* head;
  // The bytes in use of `head` and the offset of the object allocated last in
  // it, at the mark.
  size_t used;
  size_t last;
  // The number of the objects put back at the mark, and the `free_floor`, the
  // `borrowed` and the `fresh_classes` of the arena before it.
  size_t free_count;
  size_t free_floor;
  ink_arena_borrowed_t* borrowed;
  unsigned long long fresh_classes;
} ink_arena_mark_t;

/**
 * The innermost mark of `arena` until the arena is released to it: the
 * objects put back before it that are allocated after it are put back again
 * then.
 */
ink_arena_mark_t ink_arena_mark(nk_arena_t* arena);

/**
 * `mark` is the innermost of the marks not released. Frees the chunks
 * allocated after it, and the object allocated last before it can again grow
 * in place. The objects put back after it leave the free lists, and those put
 * back before it that were allocated after it are put back again.
 */
void ink_arena_release(nk_arena_t* arena, ink_arena_mark_t mark);

#endif  // NARAKU_INTERNAL_ARENA_H
