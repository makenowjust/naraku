/**
 * @file naraku/internal/compiler_runtime.h
 *
 * The context of the parts of the compiler translated to C from the Ruby of
 * lib/naraku/compiler (naraku/internal/compiler.h): the arenas of their
 * objects, one for each stage of the compilation, and the span of an error of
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
  // A stage runs, in `arena`; that of its caller is `caller_arena`.
  INK_COMPILER_RUNNING_STAGE,
  // The result of a stage, in `stage_arena`, is copied into `arena`.
  INK_COMPILER_COPYING_STAGE,
} ink_compiler_stage_t;

/**
 * The context of a compilation. The translated functions that may fail take
 * it first: they allocate their objects (the arrays of Ruby) from its arena,
 * and an error of the pattern keeps its span in it.
 *
 * A stage of the compilation (a method of `%a{stage}`, see kikyo/README.md)
 * runs in an arena of its own: its caller sets its own arena aside while it
 * runs (`ink_compiler_begin_stage`), copies its result into a new arena
 * (`ink_compiler_copy_stage`), and frees the arena of the stage and its own,
 * whose objects it does not use after the stage (`ink_compiler_end_stage`).
 * The new arena, with the result, is then that of the caller. So a function
 * that calls a stage (also through the functions it calls) takes the arena of
 * the compiler, with its inputs, and gives back the arena of its result.
 *
 * `ink_compiler_free` releases the objects of all the arenas.
 */
typedef struct {
  // The arena from which the translated functions allocate.
  nk_arena_t arena;
  // The arenas set aside while a stage runs: that of its caller, with the
  // inputs of the stage, and, while its result is copied, that of the stage
  // (empty otherwise).
  nk_arena_t caller_arena;
  nk_arena_t stage_arena;
  ink_compiler_stage_t stage;
  // The limit of the total size of the arenas, which the arena from which the
  // translated functions allocate has but for the sizes of the others.
  size_t size_limit;
  // The table of the copies of the objects of the result of a stage, while
  // it is copied, in the arena of the stage: `copies_len` entries (0, or a
  // power of two), `num_copies` of them used, at most half of them.
  ink_compiler_copied_t* copies;
  size_t copies_len;
  size_t num_copies;
  // The code of the last error of the pattern (`ink_compiler_error`),
  // `NK_SUCCESS` before it, and its span in the pattern, in bytes.
  nk_error_t error_code;
  size_t error_offset;
  size_t error_length;
  // The room of `ink_compiler_sort` in the arena (`NULL` before the first
  // sort that needs it), of `scratch_size` bytes, kept for the next sorts of
  // the arena.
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
 * Initializes `compiler` with an empty arena. Its arenas have at most
 * `size_limit` bytes in all.
 */
void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit);

/**
 * Releases the objects of `compiler`, of all its arenas.
 */
void ink_compiler_free(ink_compiler_t* compiler);

/**
 * Begins a stage, which runs in an arena of its own: the arena of `compiler`,
 * with the inputs of the stage, is set aside, and the translated functions
 * allocate from a new one. No other stage runs.
 */
void ink_compiler_begin_stage(ink_compiler_t* compiler);

/**
 * Ends a stage that failed: frees its arena, and the translated functions
 * allocate from that of its caller again.
 */
void ink_compiler_fail_stage(ink_compiler_t* compiler);

/**
 * Sets aside the arena of a stage that ran, with its result, and the
 * translated functions allocate from a new one, into which the caller copies
 * the result (by the functions of the copies of the types of naraku/internal/
 * compiler.h, through `ink_compiler_copy`).
 */
void ink_compiler_copy_stage(ink_compiler_t* compiler);

/**
 * Ends a stage whose result was copied (or failed to be): frees the arena of
 * the stage and that of its caller, whose objects the caller does not use
 * after the stage (kikyo/README.md). The arena of the copy is that of the
 * caller.
 */
void ink_compiler_end_stage(ink_compiler_t* compiler);

/**
 * The copy of the object at `object` of `size` bytes, of the result of a
 * stage, in the arena of `compiler` (`ink_compiler_copy_stage`): the copy made
 * of it before, so that an object that the result has twice is copied once
 * (`*out_fresh` false), or else a new copy of its bytes (`*out_fresh` true),
 * which the caller completes with the copies of the objects that it points
 * to. The copy of `NULL` is `NULL`.
 */
nk_error_t
ink_compiler_copy(ink_compiler_t* compiler, const void* object, size_t size, void** out_copy, bool* out_fresh);

/**
 * Copies the `size` bytes (1 or more) at `bytes` into a new object of the
 * arena of `compiler`.
 */
nk_error_t ink_compiler_dup(ink_compiler_t* compiler, const void* bytes, size_t size, void** out_copy);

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

// ==========================================================================
// The results of the encoding that the translated parts read
// ==========================================================================

/**
 * A class of case folding (`Naraku::Encoding::FoldClass` of
 * kikyo/lib/kikyo/prelude.rbs), in the arena of the compiler: its fields are
 * those of src/compiler/encoding.c, which the functions of the class read.
 */
typedef struct ink_encoding_fold_class ink_encoding_fold_class_t;

/**
 * The status of the encoding of a code and its bytes
 * (`Naraku::Encoding::EncodeResult` of kikyo/lib/kikyo/prelude.rbs), in the
 * arena of the compiler, as `ink_encoding_fold_class_t`.
 */
typedef struct ink_encoding_encode_result ink_encoding_encode_result_t;

#endif  // NARAKU_INTERNAL_COMPILER_RUNTIME_H
