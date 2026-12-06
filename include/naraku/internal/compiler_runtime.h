/**
 * @file naraku/internal/compiler_runtime.h
 *
 * The context of the parts of the compiler translated to C from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the arena of their objects
 * and the span of an error of the pattern; the methods of the arrays of Ruby
 * that take a block (`sort_by`, `bsearch_index`), which the translated
 * functions call with the block made a function of its own; and the hash
 * tables of the Hashes and the Sets of Ruby.
 */

#ifndef NARAKU_INTERNAL_COMPILER_RUNTIME_H
#define NARAKU_INTERNAL_COMPILER_RUNTIME_H

#include <naraku/arena.h>
#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/engine.h>  // for the kinds of the states of an NFA (ink_nfa_op_t)
#include <naraku/syntax.h>           // for the types of the parser that the translated parts read

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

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
  // The code of the last error of the pattern (`ink_compiler_error`),
  // `NK_SUCCESS` before it, and its span in the pattern, in bytes.
  nk_error_t error_code;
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
 * Keeps the code and the span of an error of the pattern in `compiler`, and
 * returns the error `code` (`raise PatternError.new(code, offset, length)` of
 * the Ruby).
 */
nk_error_t ink_compiler_error(ink_compiler_t* compiler, nk_error_t code, size_t offset, size_t length);

/**
 * The first of the error codes of the exception classes of the translated
 * parts (`raise Automaton::Unsupported`; naraku/internal/compiler.h has their
 * codes, from this one in their order). They are codes of the internal errors
 * that `nk_error_t` does not name: a translated function rescues them (`rescue
 * Automaton::Unsupported`), and one that would pass out is a bug.
 */
#define INK_COMPILER_EXCEPTIONS 150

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

/**
 * The hash table of the entries of a Hash or a Set of the Ruby. The entries
 * are in an array of their own, in the order in which they were added (as
 * Ruby iterates them), and each begins with its key; the table has `len`
 * slots (0, or a power of two), each the index of an entry plus 1, or 0 for
 * none. It is at most half full.
 */
typedef struct {
  size_t* items;
  size_t len;
} ink_compiler_slots_t;

/**
 * The hash of the key at `key`, by its contents.
 */
typedef uint64_t (*ink_compiler_hash_t)(const void* key);

/**
 * Whether the keys at `left` and `right` are equal, by their contents.
 */
typedef bool (*ink_compiler_equal_t)(const void* left, const void* right);

/**
 * Mixes `value` into `hash`, the hash of the values before it.
 */
static inline uint64_t ink_compiler_hash_mix(uint64_t hash, uint64_t value) {
  hash = (hash ^ value) * UINT64_C(0x9e3779b97f4a7c15);
  return hash ^ (hash >> 32);
}

/**
 * The index of the entry whose key is equal to the key at `key`, of the `len`
 * entries of `entry_size` bytes at `entries` whose hash table is `slots`, or
 * `len` if none is.
 */
size_t ink_compiler_table_find(
  const ink_compiler_slots_t* slots,
  const void* entries,
  size_t len,
  size_t entry_size,
  const void* key,
  ink_compiler_hash_t hash,
  ink_compiler_equal_t equal
);

/**
 * Adds the last of the `len` entries (1 or more) of `entry_size` bytes at
 * `entries` to their hash table `slots`, which has the others. The table grows
 * to keep it at most half full (with the entries added again), in the arena of
 * `compiler`.
 */
nk_error_t ink_compiler_table_add(
  ink_compiler_t* compiler,
  ink_compiler_slots_t* slots,
  const void* entries,
  size_t len,
  size_t entry_size,
  ink_compiler_hash_t hash
);

#endif  // NARAKU_INTERNAL_COMPILER_RUNTIME_H
