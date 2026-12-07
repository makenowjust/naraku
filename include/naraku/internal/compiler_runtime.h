/**
 * @file naraku/internal/compiler_runtime.h
 *
 * The context of the parts of the compiler translated to C from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the arenas of their
 * objects, two for each stage of the compilation, and the span of an error of
 * the pattern; the copies of the results of the stages; the methods of the
 * arrays of Ruby that take a block (`sort_by`, `bsearch_index`), which the
 * translated functions call with the block made a function of its own; and
 * the hash tables of the Hashes and the Sets of Ruby.
 */

#ifndef NARAKU_INTERNAL_COMPILER_RUNTIME_H
#define NARAKU_INTERNAL_COMPILER_RUNTIME_H

#include <naraku/arena.h>
#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/arena.h>   // for the marks of the arenas of the temporary objects
#include <naraku/internal/engine.h>  // for the kinds of the states of an NFA (ink_nfa_op_t)
#include <naraku/internal/syntax.h>  // for the lookups of the names of properties and of characters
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
 * An object of the result of a stage and its copy (see `ink_compiler_copy`):
 * an entry of the table of the copies, which has none if `object` is `NULL`.
 */
typedef struct {
  const void* object;
  void* copy;
} ink_compiler_copied_t;

/**
 * What a compilation does with the arenas of the stages (see
 * `ink_compiler_begin_stage`).
 */
typedef enum {
  // No stage runs in an arena of its own.
  INK_COMPILER_NO_STAGE,
  // A stage runs, in `arenas`; those of its caller are `caller_arenas`.
  INK_COMPILER_RUNNING_STAGE,
  // The result of a stage, in `stage_arenas`, is copied into `arenas`.
  INK_COMPILER_COPYING_STAGE,
} ink_compiler_stage_t;

/**
 * The context of a compilation. The translated functions that may fail take
 * it first, and then the arena of their objects (the arrays of Ruby), one of
 * its two `arenas`; an error of the pattern keeps its span in it.
 *
 * A stage of the compilation (a method of `%a{stage}`, see kikyo/README.md)
 * runs in arenas of its own: its caller sets its own arenas aside while it
 * runs (`ink_compiler_begin_stage`), copies its result into new arenas
 * (`ink_compiler_copy_stage`), and frees the arenas of the stage and its own,
 * whose objects it does not use after the stage (`ink_compiler_end_stage`).
 * The new arenas, with the result, are then those of the caller. So a
 * function that calls a stage (also through the functions it calls) takes the
 * arenas of the compiler, with its inputs, and gives back the arenas of its
 * result.
 *
 * `ink_compiler_free` releases the objects of all the arenas.
 */
typedef struct {
  // The arenas from which the translated functions allocate.
  nk_arena_t arenas[2];
  // The arenas set aside while a stage runs: those of its caller, with the
  // inputs of the stage, and, while its result is copied, those of the stage
  // (empty otherwise).
  nk_arena_t caller_arenas[2];
  nk_arena_t stage_arenas[2];
  ink_compiler_stage_t stage;
  // The limit of the total size of the arenas: an arena grows within it but
  // for the sizes of the others.
  size_t size_limit;
  // The table of the copies of the objects of the result of a stage, while
  // it is copied, in the first arena of the stage: `copies_len` entries (0,
  // or a power of two), `num_copies` of them used, at most half of them.
  ink_compiler_copied_t* copies;
  size_t copies_len;
  size_t num_copies;
  // The code of the last error of the pattern (`ink_compiler_error`),
  // `NK_SUCCESS` before it, and its span in the pattern, in bytes.
  nk_error_t error_code;
  size_t error_offset;
  size_t error_length;
} ink_compiler_t;

/**
 * The arena of the temporary objects of a function whose results go to
 * `arena` (one of the `arenas` of `compiler`): the other of them.
 */
static inline nk_arena_t* ink_compiler_scratch(ink_compiler_t* compiler, const nk_arena_t* arena) {
  return arena == &compiler->arenas[0] ? &compiler->arenas[1] : &compiler->arenas[0];
}

/**
 * `err`, after `scratch` is released to `mark`: the value of a return of a
 * translated function that marked its `scratch` (`ink_compiler_scratch`) at
 * its entry, of its result or of its error.
 */
static inline nk_error_t ink_compiler_leave(nk_arena_t* scratch, ink_arena_mark_t mark, nk_error_t err) {
  ink_arena_release(scratch, mark);
  return err;
}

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
 * Initializes `compiler` with empty arenas. Its arenas have at most
 * `size_limit` bytes in all.
 */
void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit);

/**
 * Releases the objects of `compiler`, of all its arenas.
 */
void ink_compiler_free(ink_compiler_t* compiler);

/**
 * Begins a stage, which runs in arenas of its own: the arenas of `compiler`,
 * with the inputs of the stage, are set aside, and the translated functions
 * allocate from new ones. No other stage runs.
 */
void ink_compiler_begin_stage(ink_compiler_t* compiler);

/**
 * Ends a stage that failed: frees its arenas, and the translated functions
 * allocate from those of its caller again.
 */
void ink_compiler_fail_stage(ink_compiler_t* compiler);

/**
 * Sets aside the arenas of a stage that ran, with its result, and the
 * translated functions allocate from new ones, into which the caller copies
 * the result (by the functions of the copies of the types of naraku/internal/
 * compiler.h, through `ink_compiler_copy`).
 */
void ink_compiler_copy_stage(ink_compiler_t* compiler);

/**
 * Ends a stage whose result was copied (or failed to be): frees the arenas of
 * the stage and those of its caller, whose objects the caller does not use
 * after the stage (kikyo/README.md). The arenas of the copy are those of the
 * caller.
 */
void ink_compiler_end_stage(ink_compiler_t* compiler);

/**
 * The copy of the object at `object` of `size` bytes, of the result of a
 * stage, in `arena`, one of the arenas of `compiler` after
 * `ink_compiler_copy_stage`: the copy made of it before, so that an object
 * that the result has twice is copied once (`*out_fresh` false), or else a
 * new copy of its bytes (`*out_fresh` true), which the caller completes with
 * the copies of the objects that it points to. The copy of `NULL` is `NULL`.
 */
nk_error_t ink_compiler_copy(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  const void* object,
  size_t size,
  void** out_copy,
  bool* out_fresh
);

/**
 * Copies the `size` bytes (1 or more) at `bytes` into a new object of `arena`,
 * one of the arenas of `compiler`.
 */
nk_error_t
ink_compiler_dup(ink_compiler_t* compiler, nk_arena_t* arena, const void* bytes, size_t size, void** out_copy);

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
 * Allocates `size` bytes from `arena`, one of the arenas of `compiler` (not
 * initialized). The arenas of `compiler` have its limit in all.
 */
nk_error_t ink_compiler_alloc(ink_compiler_t* compiler, nk_arena_t* arena, size_t size, void** out_ptr);

/**
 * Grows the items `*items` in `arena` of an array of capacity `*cap` items of
 * `item_size` bytes to at least `min_cap` items (twice as many at least, as
 * an Array of Ruby grows, and 2 at least, as most arrays of the compiler are
 * short), and updates `*cap`. The old items, if they move, are put back into
 * the arena that has them (`ink_compiler_put_back`).
 */
nk_error_t ink_compiler_grow(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  void** items,
  size_t* cap,
  size_t min_cap,
  size_t item_size
);

/**
 * Puts the object `ptr` of `size` bytes back into the arena of `compiler`
 * that has it, one of its `arenas`, to be allocated again
 * (`ink_arena_put_back`): the old items of an array that grew, the old hash
 * table of a Hash or a Set, and the objects of `clear` of the Ruby. An object
 * of none of them (of the caller of a stage) is left as it is.
 */
void ink_compiler_put_back(ink_compiler_t* compiler, void* ptr, size_t size);

/**
 * Allocates the items of an empty array (of capacity `*cap` 0) in `arena`:
 * room for `len` items (1 or more) of `item_size` bytes, no more, as for an
 * array whose length is known when it is made, and sets `*cap` to `len`.
 */
nk_error_t ink_compiler_alloc_items(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  void** items,
  size_t* cap,
  size_t len,
  size_t item_size
);

/**
 * Sorts the `len` items of `item_size` bytes at `items` by `compare`, stably:
 * the items that compare equal keep their order (`sort_by!` of the Ruby, whose
 * order of such items is not given). It merges runs of the items through a
 * room as large as them, which it takes from `arena` and releases after the
 * sort.
 */
nk_error_t ink_compiler_sort(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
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
 * to keep it at most half full (with the entries added again), in `arena`, and
 * the old table is put back (`ink_compiler_put_back`).
 */
nk_error_t ink_compiler_table_add(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  ink_compiler_slots_t* slots,
  const void* entries,
  size_t len,
  size_t entry_size,
  ink_compiler_hash_t hash
);

#endif  // NARAKU_INTERNAL_COMPILER_RUNTIME_H
