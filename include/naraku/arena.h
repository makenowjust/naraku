/**
 * @file naraku/arena.h
 */

#ifndef NARAKU_ARENA_H
#define NARAKU_ARENA_H

#include <naraku/common.h>

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ink_arena_chunk ink_arena_chunk_t;
typedef struct ink_arena_free ink_arena_free_t;
typedef struct ink_arena_borrowed ink_arena_borrowed_t;

/**
 * The number of the free lists of an arena: the list `k` has the objects of
 * `2^k` bytes up to `2^(k+1)` (the last one, those larger).
 */
#define INK_ARENA_FREE_CLASSES 48

/**
 * Structure representing an arena: a region from which objects are allocated
 * one by one and released all at once.
 *
 * The fields are internal. An arena is initialized by `ink_arena_init` and
 * released by `ink_arena_free` (`include/naraku/internal/arena.h`).
 */
typedef struct {
  ink_arena_chunk_t* head;  // the chunk allocated last; objects are allocated from it
  size_t size;              // the total size of the chunks
  size_t size_limit;        // the upper limit of `size`
  // The objects put back to be allocated again (`ink_arena_put_back`), by the
  // classes of their sizes, each list the last put back first (a list is read
  // only if its class is in `free_classes`); the classes whose lists are not
  // empty (a bit each); the classes whose first objects may have been put back
  // after the innermost mark (all those that have); and the number of the
  // objects put back so far, which numbers them.
  ink_arena_free_t* free_lists[INK_ARENA_FREE_CLASSES];
  unsigned long long free_classes;
  unsigned long long fresh_classes;
  size_t free_count;
  // The number of the objects put back before the innermost mark: the objects
  // put back before it that are allocated again after it (`borrowed`) are put
  // back again when the arena is released to it.
  size_t free_floor;
  ink_arena_borrowed_t* borrowed;
} nk_arena_t;

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_ARENA_H
