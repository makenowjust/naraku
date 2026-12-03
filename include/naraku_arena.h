/**
 * @file naraku_arena.h
 */

#ifndef NARAKU_ARENA_H
#define NARAKU_ARENA_H

#include <naraku_common.h>

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ink_arena_chunk ink_arena_chunk_t;

/**
 * Structure representing an arena: a region from which objects are allocated
 * one by one and released all at once.
 *
 * The fields are internal. An arena is initialized by `ink_arena_init` and
 * released by `ink_arena_free` (`include/internal/naraku_arena_internal.h`).
 */
typedef struct {
  ink_arena_chunk_t* head;  // the chunk allocated last; objects are allocated from it
  size_t size;              // the total size of the chunks
  size_t size_limit;        // the upper limit of `size`
} nk_arena_t;

#ifdef __cplusplus
}
#endif

#endif  // NARAKU_ARENA_H
