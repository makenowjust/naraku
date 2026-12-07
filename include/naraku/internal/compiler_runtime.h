/**
 * @file naraku/internal/compiler_runtime.h
 *
 * The context of the parts of the compiler translated to C from the Ruby of
 * lib/naraku/compiler: the arenas of their objects, two for each stage of the
 * compilation, and the span of an error of the pattern; the copies of the
 * results of the stages; the methods of the arrays of Ruby that take a block,
 * with the block made a function of its own; and the hash tables of the
 * Hashes and the Sets of Ruby.
 */

#ifndef NARAKU_INTERNAL_COMPILER_RUNTIME_H
#define NARAKU_INTERNAL_COMPILER_RUNTIME_H

#include <naraku/arena.h>
#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/syntax.h>
#include <naraku/syntax.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// ==========================================================================
//
// src/compiler/runtime.c
//
// ==========================================================================

/** An entry of the table of the copies, which has none if `object` is `NULL`. */
typedef struct {
  const void* object;
  void* copy;
} ink_compiler_copied_t;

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
 * it first, and then the arena of their objects, one of its two `arenas`.
 *
 * A stage of the compilation (a method of `%a{stage}`) runs in arenas of its
 * own: its caller sets its own arenas aside while it runs, copies its result
 * into new arenas, and frees the arenas of the stage and its own, whose
 * objects it does not use after the stage. The new arenas, with the result,
 * are then those of the caller. So a function that calls a stage, also
 * through the functions it calls, takes the arenas with its inputs, and gives
 * back the arenas of its result.
 */
typedef struct {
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
  // While the result of a stage is copied, in the first arena of the stage:
  // `copies_len` entries (0, or a power of two), at most half of them used.
  ink_compiler_copied_t* copies;
  size_t copies_len;
  size_t num_copies;
  // The last error of the pattern, `NK_SUCCESS` before it, and its span in
  // bytes.
  nk_error_t error_code;
  size_t error_offset;
  size_t error_length;
} ink_compiler_t;

/**
 * The other of the two `arenas`, for the temporary objects of a function
 * whose results go to `arena`.
 */
static inline nk_arena_t* ink_compiler_scratch(ink_compiler_t* compiler, const nk_arena_t* arena) {
  return arena == &compiler->arenas[0] ? &compiler->arenas[1] : &compiler->arenas[0];
}

/**
 * `err`, after `scratch` is released to `mark`: for a return of a translated
 * function that marked its scratch at its entry.
 */
static inline nk_error_t ink_compiler_leave(nk_arena_t* scratch, ink_arena_mark_t mark, nk_error_t err) {
  ink_arena_release(scratch, mark);
  return err;
}

typedef int (*ink_compiler_compare_t)(const void* left, const void* right, void* context);

typedef bool (*ink_compiler_predicate_t)(const void* item, void* context);

/** The arenas have at most `size_limit` bytes in all. */
void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit);

void ink_compiler_free(ink_compiler_t* compiler);

/**
 * The arenas of `compiler`, with the inputs of the stage, are set aside, and
 * the translated functions allocate from new ones. No other stage runs.
 */
void ink_compiler_begin_stage(ink_compiler_t* compiler);

/** Frees the arenas of a stage that failed; those of its caller are used again. */
void ink_compiler_fail_stage(ink_compiler_t* compiler);

/**
 * Sets aside the arenas of a stage that ran, with its result; the translated
 * functions allocate from new ones, into which the caller copies the result.
 */
void ink_compiler_copy_stage(ink_compiler_t* compiler);

/**
 * Frees the arenas of a stage whose result was copied (or failed to be), and
 * those of its caller, whose objects the caller does not use after the stage.
 * The arenas of the copy are then those of the caller.
 */
void ink_compiler_end_stage(ink_compiler_t* compiler);

/**
 * The copy of an object of the result of a stage: the copy made of it before,
 * so that an object that the result has twice is copied once (`*out_fresh`
 * false), or else a new copy of its bytes, which the caller completes with the
 * copies of the objects that it points to. The copy of `NULL` is `NULL`.
 */
nk_error_t ink_compiler_copy(
  ink_compiler_t* compiler,
  nk_arena_t* arena,
  const void* object,
  size_t size,
  void** out_copy,
  bool* out_fresh
);

/** `size` is 1 or more. */
nk_error_t
ink_compiler_dup(ink_compiler_t* compiler, nk_arena_t* arena, const void* bytes, size_t size, void** out_copy);

/**
 * `raise PatternError.new(code, offset, length)`: keeps the code and the span
 * in `compiler`, and returns `code`.
 */
nk_error_t ink_compiler_error(ink_compiler_t* compiler, nk_error_t code, size_t offset, size_t length);

/**
 * The first of the error codes of the exception classes of the translated
 * parts, internal errors that `nk_error_t` does not name: a translated
 * function rescues them, and one that would pass out is a bug.
 */
#define INK_COMPILER_EXCEPTIONS 150

/** Not initialized. The arenas of `compiler` have its limit in all. */
nk_error_t ink_compiler_alloc(ink_compiler_t* compiler, nk_arena_t* arena, size_t size, void** out_ptr);

/**
 * Grows the items to at least `min_cap`: twice as many at least, as an Array
 * of Ruby grows, and 2 at least, as most arrays of the compiler are short.
 * The old items, if they move, are put back.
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
 * Puts the object back into the arena of `compiler` that has it, to be
 * allocated again: the old items of an array that grew, the old hash table of
 * a Hash or a Set, and the objects of `clear`. An object of none of them (of
 * the caller of a stage) is left as it is.
 */
void ink_compiler_put_back(ink_compiler_t* compiler, void* ptr, size_t size);

/**
 * Allocates room for `len` items (1 or more), no more, for an empty array
 * whose length is known when it is made, and sets `*cap` to `len`.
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
 * Sorts stably, unlike `sort_by!` of Ruby, whose order of the items that
 * compare equal is not given. It merges runs of the items through a room as
 * large as them, taken from `arena` and released after the sort.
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
 * `bsearch_index` of Ruby, finding the minimum: the items that do not satisfy
 * `predicate` are all before those that do. `len` if none does.
 */
size_t ink_compiler_bsearch_index(
  const void* items,
  size_t len,
  size_t item_size,
  ink_compiler_predicate_t predicate,
  void* context
);

/**
 * The hash table of a Hash or a Set of Ruby. The entries are in an array of
 * their own, in the order in which they were added (as Ruby iterates them),
 * and each begins with its key; the table has `len` slots (0, or a power of
 * two), each the index of an entry plus 1, or 0 for none. It is at most half
 * full.
 */
typedef struct {
  size_t* items;
  size_t len;
} ink_compiler_slots_t;

/** By the contents of the key. */
typedef uint64_t (*ink_compiler_hash_t)(const void* key);

/** By the contents of the keys. */
typedef bool (*ink_compiler_equal_t)(const void* left, const void* right);

static inline uint64_t ink_compiler_hash_mix(uint64_t hash, uint64_t value) {
  hash = (hash ^ value) * UINT64_C(0x9e3779b97f4a7c15);
  return hash ^ (hash >> 32);
}

/** `len` if none is. */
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
 * Adds the last of the entries to `slots`, which has the others. The table
 * grows to keep it at most half full, and the old table is put back.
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
