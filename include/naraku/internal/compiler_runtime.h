/**
 * @file naraku/internal/compiler_runtime.h
 *
 * The runtime of the parts of the compiler translated to C from the Ruby of
 * lib/naraku/compiler.
 */

#ifndef NARAKU_INTERNAL_COMPILER_RUNTIME_H
#define NARAKU_INTERNAL_COMPILER_RUNTIME_H

#include <naraku/encoding.h>
#include <naraku/error.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/assertions.h>
#include <naraku/internal/encoding_cache.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/jump.h>
#include <naraku/internal/syntax.h>
#include <naraku/syntax.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

/** Empty if `object` is `NULL`. */
typedef struct {
  const void* object;
  void* copy;
} ink_compiler_copied_t;

typedef enum {
  INK_COMPILER_NO_STAGE,
  INK_COMPILER_RUNNING_STAGE,
  INK_COMPILER_COPYING_STAGE,
} ink_compiler_stage_t;

#define INK_COMPILER_FIRST_COPIES 64

/** The scratch arena of a function that an error may leave, which the error releases. */
typedef struct ink_compiler_frame {
  ink_arena_t* arena;
  ink_arena_mark_t mark;
  struct ink_compiler_frame* prev;
} ink_compiler_frame_t;

/** Where an error goes: the innermost `ink_compiler_run`. */
typedef struct ink_compiler_rescue {
  NARAKU_XJMP_BUF env;
  struct ink_compiler_rescue* prev;
  // The frames before the run.
  ink_compiler_frame_t* frames;
} ink_compiler_rescue_t;

/**
 * A stage (a method of `%a{stage}`) runs in arenas of its own, and its caller
 * copies its result into new arenas and frees the old ones, so a function that
 * calls a stage, also indirectly, gives back other arenas than it took.
 */
typedef struct {
  ink_arena_t arenas[2];
  // Set aside while a stage runs; `stage_arenas` only while its result is copied.
  ink_arena_t caller_arenas[2];
  ink_arena_t stage_arenas[2];
  // Of all the arenas, so that a chunk given up by one is taken by another.
  ink_arena_spare_t spare;
  ink_compiler_stage_t stage;
  // Of all the arenas together.
  size_t size_limit;
  // `copies_len` is 0 or a power of two, and at most half of them are used.
  ink_compiler_copied_t* copies;
  size_t copies_len;
  size_t num_copies;
  // The first table of the copies, so that the copies of a small result take no chunk.
  ink_compiler_copied_t first_copies[INK_COMPILER_FIRST_COPIES];
  ink_compiler_rescue_t* rescue;
  ink_compiler_frame_t* frames;
  // The code of the error that went to `rescue`.
  nk_error_t thrown;
  // The last error of the pattern and its span in bytes.
  nk_error_t error_code;
  size_t error_offset;
  size_t error_length;
} ink_compiler_t;

/** For the temporary objects of a function whose results go to `arena`. */
static inline ink_arena_t* ink_compiler_scratch(ink_compiler_t* compiler, const ink_arena_t* arena) {
  return arena == &compiler->arenas[0] ? &compiler->arenas[1] : &compiler->arenas[0];
}

static inline void ink_compiler_enter(ink_compiler_t* compiler, ink_compiler_frame_t* frame, ink_arena_t* scratch) {
  frame->arena = scratch;
  frame->mark = ink_arena_mark(scratch);
  frame->prev = compiler->frames;
  compiler->frames = frame;
}

/** Releases the scratch arena of `frame`, the innermost frame. */
static inline void ink_compiler_leave(ink_compiler_t* compiler, ink_compiler_frame_t* frame) {
  INK_ASSERT(compiler->frames == frame);
  compiler->frames = frame->prev;
  ink_arena_release(frame->arena, frame->mark);
}

typedef int (*ink_compiler_compare_t)(const void* left, const void* right, void* context);

typedef bool (*ink_compiler_predicate_t)(const void* item, void* context);

void ink_compiler_init(ink_compiler_t* compiler, size_t size_limit);

/** Also after an error, which may leave a stage running. */
void ink_compiler_free(ink_compiler_t* compiler);

typedef void (*ink_compiler_body_t)(ink_compiler_t* compiler, void* context);

/**
 * Runs `body`, and returns `NK_SUCCESS` or the code of the error that it
 * threw. The functions of the compiler throw their errors, and so they are
 * called in `body`.
 */
nk_error_t ink_compiler_run(ink_compiler_t* compiler, ink_compiler_body_t body, void* context);

/** Goes to the innermost `ink_compiler_run` with `code`, releasing the frames that it leaves. */
__attribute__((noreturn)) void ink_compiler_throw(ink_compiler_t* compiler, nk_error_t code);

/** No other stage may be running. */
void ink_compiler_begin_stage(ink_compiler_t* compiler);

void ink_compiler_copy_stage(ink_compiler_t* compiler);

/** Also frees the arenas of the caller, whose objects it does not use after the stage. */
void ink_compiler_end_stage(ink_compiler_t* compiler);

/**
 * An object already copied gives the same copy (`*out_fresh` false); a fresh
 * copy has only its bytes, and the caller copies the objects it points to.
 */
void* ink_compiler_copy(ink_compiler_t* compiler, ink_arena_t* arena, const void* object, size_t size, bool* out_fresh);

/** `size` is 1 or more. */
void* ink_compiler_dup(ink_compiler_t* compiler, ink_arena_t* arena, const void* bytes, size_t size);

/** `raise PatternError.new(code, offset, length)`. */
__attribute__((noreturn)) void
ink_compiler_error(ink_compiler_t* compiler, nk_error_t code, size_t offset, size_t length);

/** The first code of the internal exceptions, which the translated functions rescue; one passing out is a bug. */
#define INK_COMPILER_EXCEPTIONS 150

/** `ink_compiler_alloc` but for its fast path. */
void* ink_compiler_alloc_slow(ink_compiler_t* compiler, ink_arena_t* arena, size_t size);

/** Not initialized. */
static inline void* ink_compiler_alloc(ink_compiler_t* compiler, ink_arena_t* arena, size_t size) {
  size_t aligned_size = ink_arena_align_up(size == 0 ? 1 : size);
  if (ink_arena_fits(arena, size) && ink_arena_no_free_object(arena, aligned_size)) {
    return ink_arena_bump(arena, aligned_size);
  }
  return ink_compiler_alloc_slow(compiler, arena, size);
}

/** Doubles as an Array of Ruby, and to 2 at least as most arrays of the compiler are short. */
void ink_compiler_grow(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  void** items,
  size_t* cap,
  size_t min_cap,
  size_t item_size
);

/** An object in none of the arenas of `compiler` (of the caller of a stage) is left as it is. */
static inline void ink_compiler_put_back(ink_compiler_t* compiler, void* ptr, size_t size) {
  ink_arena_put_back_either(&compiler->arenas[0], &compiler->arenas[1], ptr, size);
}

/** Exactly `len` items (1 or more). */
static inline void*
ink_compiler_alloc_items(ink_compiler_t* compiler, ink_arena_t* arena, size_t* cap, size_t len, size_t item_size) {
  INK_ASSERT(*cap == 0 && len > 0);
  if (len > SIZE_MAX / item_size) {
    ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
  }
  void* items = ink_compiler_alloc(compiler, arena, len * item_size);
  *cap = len;
  return items;
}

/**
 * An array of `size` bytes and its `len` items (1 or more) after it, in one
 * object. Not initialized.
 */
static inline void* ink_compiler_alloc_with_items(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  size_t size,
  size_t len,
  size_t item_size,
  void** out_items
) {
  INK_ASSERT(len > 0);
  size_t offset = ink_arena_align_up(size);
  if (len > (SIZE_MAX - offset) / item_size) {
    ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
  }
  void* array = ink_compiler_alloc(compiler, arena, offset + len * item_size);
  *out_items = (unsigned char*)array + offset;
  return array;
}

/** Stable, unlike `sort_by!` of Ruby; takes room as large as the items from `arena` while it sorts. */
void ink_compiler_sort(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  void* items,
  size_t len,
  size_t item_size,
  ink_compiler_compare_t compare,
  void* context
);

/** The items that do not satisfy `predicate` must all be before those that do. `len` if none does. */
size_t ink_compiler_bsearch_index(
  const void* items,
  size_t len,
  size_t item_size,
  ink_compiler_predicate_t predicate,
  void* context
);

/**
 * The hash table of a Hash or a Set of Ruby, over the entries in the order of
 * insertion, each beginning with its key. `len` is 0 or a power of two, each
 * slot is the index of an entry plus 1 or 0, and it is at most half full.
 */
typedef struct {
  size_t* items;
  size_t len;
} ink_compiler_slots_t;

typedef uint64_t (*ink_compiler_hash_t)(const void* key);

typedef bool (*ink_compiler_equal_t)(const void* left, const void* right);

static inline uint64_t ink_compiler_hash_mix(uint64_t hash, uint64_t value) {
  hash = (hash ^ value) * UINT64_C(0x9e3779b97f4a7c15);
  return hash ^ (hash >> 32);
}

/** Mixes the bytes into `hash`, 8 of them at a time. */
static inline uint64_t ink_compiler_hash_bytes(uint64_t hash, const uint8_t* bytes, size_t len) {
  size_t i = 0;
  for (; len - i >= 8; i += 8) {
    uint64_t word;
    memcpy(&word, bytes + i, 8);
    hash = ink_compiler_hash_mix(hash, word);
  }
  uint64_t rest = 0;
  for (size_t j = 0; i + j < len; j++) {
    rest |= (uint64_t)bytes[i + j] << (8 * j);
  }
  return ink_compiler_hash_mix(hash, rest);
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

/** Adds the last of the entries to `slots`, which has the others. */
void ink_compiler_table_add(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  ink_compiler_slots_t* slots,
  const void* entries,
  size_t len,
  size_t entry_size,
  ink_compiler_hash_t hash
);

#endif  // NARAKU_INTERNAL_COMPILER_RUNTIME_H
