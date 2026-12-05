/**
 * @file naraku/internal/compiler_runtime.h
 *
 * The context of the parts of the compiler translated to C from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the arena of their objects
 * and the span of an error of the pattern.
 */

#ifndef NARAKU_INTERNAL_COMPILER_RUNTIME_H
#define NARAKU_INTERNAL_COMPILER_RUNTIME_H

#include <naraku/arena.h>
#include <naraku/error.h>

#include <stddef.h>

// ==========================================================================
//
// src/compiler/runtime.c
//
// ==========================================================================

/**
 * The context of a compilation. The translated functions that may fail take
 * it first: they allocate their objects (the arrays of Ruby) from its arena,
 * which releases them all at once, and an error of the pattern keeps its span
 * in it.
 */
typedef struct {
  nk_arena_t arena;
  // The span of the last error of the pattern (`ink_compiler_error`) in the
  // pattern, in bytes.
  size_t error_offset;
  size_t error_length;
} ink_compiler_t;

/**
 * Initializes `compiler` with an empty arena of at most `size_limit` bytes.
 */
void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit);

/**
 * Releases the objects of `compiler`.
 */
void ink_compiler_free(ink_compiler_t* compiler);

/**
 * Keeps the span of an error of the pattern in `compiler`, and returns the
 * error `code` (`raise PatternError.new(code, offset, length)` of the Ruby).
 */
nk_error_t ink_compiler_error(ink_compiler_t* compiler, nk_error_t code, size_t offset, size_t length);

/**
 * Allocates `size` bytes from the arena of `compiler` (not initialized).
 */
nk_error_t ink_compiler_alloc(ink_compiler_t* compiler, size_t size, void** out_ptr);

/**
 * Grows the items `*items` of an array of capacity `*cap` items of
 * `item_size` bytes to at least `min_cap` items (twice as many at least, as
 * an Array of Ruby grows), and updates `*cap`.
 */
nk_error_t ink_compiler_grow(ink_compiler_t* compiler, void** items, size_t* cap, size_t min_cap, size_t item_size);

#endif  // NARAKU_INTERNAL_COMPILER_RUNTIME_H
