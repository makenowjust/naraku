/**
 * @file naraku/internal/compiler_runtime.h
 *
 * The context of the parts of the compiler translated to C from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the arena of their objects
 * and the span of an error of the pattern; and the methods of the arrays of
 * Ruby that take a block (`sort_by`, `bsearch_index`), which the translated
 * functions call with the block made a function of its own.
 */

#ifndef NARAKU_INTERNAL_COMPILER_RUNTIME_H
#define NARAKU_INTERNAL_COMPILER_RUNTIME_H

#include <naraku/arena.h>
#include <naraku/error.h>

#include <stdbool.h>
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
  // The room of `ink_compiler_sort` in the arena (`NULL` before the first
  // sort that needs it), of `scratch_size` bytes, kept for the next sorts.
  void* scratch;
  size_t scratch_size;
} ink_compiler_t;

/**
 * Compares the items at `left` and `right`: negative if `left` goes before
 * `right`, positive if after, and zero if neither. `context` is the one given
 * to the function that calls it.
 */
typedef int (*ink_compiler_compare_t)(const void* left, const void* right, void* context);

/**
 * Whether the item at `item` satisfies a condition. `context` is the one
 * given to the function that calls it.
 */
typedef bool (*ink_compiler_predicate_t)(const void* item, void* context);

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

/**
 * Sorts the `len` items of `item_size` bytes at `items` by `compare`, stably:
 * the items that compare equal keep their order (`sort_by!` of the Ruby, whose
 * order of such items is not given). It merges runs of the items through a
 * room as large as them, which it takes from the arena of `compiler` and keeps
 * for the next sorts.
 */
nk_error_t ink_compiler_sort(
  ink_compiler_t* compiler,
  void* items,
  size_t len,
  size_t item_size,
  ink_compiler_compare_t compare,
  void* context
);

/**
 * The index of the first of the `len` items of `item_size` bytes at `items`
 * that satisfies `predicate`, or `len` if none does, where the items that do
 * not satisfy it are all before those that do (`bsearch_index` of the Ruby,
 * finding the minimum).
 */
size_t ink_compiler_bsearch_index(
  const void* items,
  size_t len,
  size_t item_size,
  ink_compiler_predicate_t predicate,
  void* context
);

#endif  // NARAKU_INTERNAL_COMPILER_RUNTIME_H
