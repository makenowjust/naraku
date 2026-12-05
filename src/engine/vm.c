// The virtual machine of the matching: a backtracking machine that runs a
// program (naraku/internal/engine.h) from a position of a string.
//
// It keeps the current position, the registers, the stack of the choices to
// come back to, and the trail. A choice is an instruction and a position to
// come back to, with the height of the trail when it was pushed. The trail
// logs the changes of the registers: each change pushes the value before it,
// and coming back to a choice undoes the changes logged after it, so that the
// registers are again as they were when the choice was pushed.
//
// The registers of the program:
//
// - the ranges of the groups (`INK_UNSET` for a group that is not set), the
//   whole match first, whose beginning is set by `\K` (unset for where the
//   matching was tried from);
// - of each group, a mark and a value, for the check of an empty iteration
//   (not undone by the trail).
//
// The registers of each depth of the calls of subexpressions, in a frame (one
// after another from the depth 0, as deep as the calls have gone):
//
// - the instruction the call returns to;
// - the position where each group was entered (for the range it gets when
//   it is left);
// - of each repetition, the number of its iterations, and where its current
//   iteration began (the position, and the height of the trail);
// - of each atomic group, the height of the stack of the choices when it was
//   entered;
// - of each lookaround, the height of the stack of the choices and the
//   position when it was entered;
// - of each absence operator, the position where it was entered, the
//   position X is read from and the one before it, the nearest end of a match
//   of X, and the height of the stack of the choices when it was entered;
// - the ranges of the groups set at the depth, for the back references with
//   a level (kept after the calls of the depth return).
//
// The changes of the registers of a frame are undone in the frame: a call
// and a return are in the trail too.
//
// The instructions are dispatched by the addresses of their labels (token
// threading) with GCC and Clang, and by a `switch` otherwise (or with
// NARAKU_VM_SWITCH).

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_nfa.h>
#include <naraku/internal/engine_read.h>
#include <naraku/scheme.h>

#include "generated/insns.h"

#include <string.h>

#if (defined(__GNUC__) || defined(__clang__)) && !defined(NARAKU_VM_SWITCH)
#define VM_THREADED 1
// The addresses of the labels are an extension of GCC and Clang.
#if defined(__clang__)
#pragma clang diagnostic ignored "-Wgnu-label-as-value"
#endif
#pragma GCC diagnostic ignored "-Wpedantic"
#else
#define VM_THREADED 0
#endif

// ============================================================================
//
// The state
//
// ============================================================================

typedef struct {
  uint32_t pc;
  size_t pos;
  size_t trail;
} choice_t;

// The kinds of the entries of the trail.
typedef enum {
  // A group was entered: `index` the group, `a` and `b` its range before, `c`
  // where it was entered before.
  TRAIL_CAPTURE_ENTER,
  // A group was set: `index` the group, `a` and `b` its range before, `c` 1
  // if it was set reading backward (its end where it was entered), else 0.
  TRAIL_CAPTURE,
  // An iteration of a repetition began: `index` the repetition, `a` and `b`
  // where the previous one began (the position, the height of the trail).
  TRAIL_LOOP,
  // The number of the iterations of a repetition changed: `index` the
  // repetition, `a` the number before.
  TRAIL_COUNT,
  // A group was set at the depth of the frame: `index` the group, `a` and `b`
  // its range at the depth before.
  TRAIL_LEVEL,
  // A call: `a` the instruction to return to of the frame of the call
  // before, `b` the frame of the caller.
  TRAIL_CALL,
  // A return: `a` the frame returned from.
  TRAIL_RETURN,
  // An absence operator was entered: `index` the absence, `a` the position
  // where it was entered before.
  TRAIL_ABSENCE,
} trail_kind_t;

typedef struct {
  uint32_t kind;
  uint32_t index;
  size_t a;
  size_t b;
  size_t c;
} trail_t;

// A key of a memo point that the matching reached, whose matching is not
// known yet (see "The memo table").
typedef struct {
  // The first key of the bits of its value, and the position.
  size_t key;
  size_t pos;
  // The matching from the key failed when the matching backtracks below
  // this height of the stack of the choices.
  size_t height;
  // The height of the trail when it was reached.
  size_t trail;
  // The values of the groups of the key of a point with groups, in the
  // values of the memo table.
  size_t vals;
  uint32_t point;
  // The outermost atomic group the matching from the key went to the end
  // of, or `INK_NO_MEMO`.
  uint32_t atomic;
} memo_entry_t;

// A slot of the memo table: a key (`SIZE_MAX` for none) at a position, with
// the values of its groups (`nvals` of them from `vals` in the values of the
// memo table), its record (for a key of a point with groups; 0 if it is not
// known yet), and the groups that the matching from it set (`count` of them
// from `at`, `SIZE_MAX` if they are not recorded).
typedef struct {
  size_t key;
  size_t pos;
  size_t vals;
  size_t at;
  size_t count;
  uint32_t nvals;
  uint32_t value;
} memo_slot_t;

struct ink_matching_state {
  choice_t* choices;
  size_t choices_cap;
  trail_t* trail;
  size_t trail_cap;
  size_t* regs;
  size_t regs_cap;
  // The limit of the steps of a search, and of the bytes of the stacks
  // (`SIZE_MAX` for none).
  size_t step_limit;
  size_t stack_limit;
  // The boundaries of the grapheme clusters of the string of a matching, by
  // the charset of each mode: their caches, and the storage of each.
  nk_grapheme_cache_t graphemes[2];
  uint64_t* grapheme_bits[2];
  size_t grapheme_bits_cap[2];
  // The memo table (see "The memo table"): its chunks by their indices, the
  // number of the entries, the range of the indices of the chunks that may
  // be made (from `memo_lo`, below `memo_hi`), the words of each chunk (the
  // keys of the program it is for), the bytes of the chunks and the
  // entries, the limit of those, and when the matchings use the table.
  uint64_t** memo_chunks;
  size_t memo_chunks_cap;
  size_t memo_lo;
  size_t memo_hi;
  size_t memo_chunk_words;
  size_t memo_bytes;
  size_t memo_limit;
  ink_memo_mode_t memo_mode;
  // The keys whose matching is not known yet, in the order they were
  // reached.
  memo_entry_t* memo_stack;
  size_t memo_stack_cap;
  size_t memo_top;
  // The slots of the memo table (`memo_slot_t`): the keys of the points
  // with groups, and the groups set by the matching from the keys of the
  // points in positive lookarounds that went to the end. A table of
  // `memo_slots_cap` slots (a power of 2, or 0) by the key, the position and
  // the values of its groups, `memo_slots_used` of them used; and their
  // values (`memo_values_len` in all): the values of the groups of the keys,
  // and the groups set, three values of each (4 times the number, plus 1 if
  // the group was not entered after the key, when its start is where it was
  // entered before, plus 2 if it was set reading backward, when its end is;
  // the start; the end). Then the stamps of the groups, of those entered,
  // of those set backward and a list of them, to collect them; and the
  // groups of the key that `memo_visit` found.
  memo_slot_t* memo_slots;
  size_t memo_slots_cap;
  size_t memo_slots_used;
  size_t* memo_values;
  size_t memo_values_cap;
  size_t memo_values_len;
  size_t* memo_scratch;
  size_t memo_scratch_cap;
  size_t memo_stamp;
  size_t memo_replay;
  size_t memo_replay_count;
  // Whether the memo table is ready for the matchings (`memo_start`), and
  // the program, the string and where the matching began of the last search
  // whose records it has.
  bool memo_active;
  // The visits of the instructions that may be memo points before the
  // matchings use the memo table (`INK_MEMO_AUTO`), which a search again
  // goes on counting.
  size_t memo_countdown;
  const ink_program_t* memo_prog;
  const uint8_t* memo_str;
  size_t memo_len;
  size_t memo_begin;
  // The end of the match of the last search, where keys of the matching
  // that was not over may be recorded (`SIZE_MAX` for no match).
  size_t memo_open_pos;
  // How the matchings run, the buffers of the Pike VM, and the DFAs
  // (forward and reverse) with the limit of each.
  ink_engine_t engine;
  ink_pike_buffers_t pike;
  ink_dfa_t dfas[2];
  size_t dfa_limit;
};

#define INITIAL_CAP 64

nk_error_t ink_matching_state_new(ink_matching_state_t** out) {
  ink_matching_state_t* state = NARAKU_XMALLOC(sizeof(ink_matching_state_t));
  if (state == NULL) {
    *out = NULL;
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  memset(state, 0, sizeof(*state));
  nk_pattern_limits_t limits = nk_pattern_limits_default();
  ink_matching_state_set_limits(state, &limits);
  *out = state;
  return NK_SUCCESS;
}

void ink_matching_state_set_limits(ink_matching_state_t* state, const nk_pattern_limits_t* limits) {
  state->step_limit = limits->max_match_steps;
  state->stack_limit = limits->max_match_stack_size;
  state->memo_limit = limits->max_memo_table_size;
  state->dfa_limit = limits->max_dfa_cache_size;
}

void ink_matching_state_set_memo_mode(ink_matching_state_t* state, ink_memo_mode_t mode) {
  state->memo_mode = mode;
}

void ink_matching_state_set_engine(ink_matching_state_t* state, ink_engine_t engine) {
  state->engine = engine;
}

static void memo_clear(ink_matching_state_t* state);

void ink_matching_state_free(ink_matching_state_t* state) {
  if (state == NULL) {
    return;
  }
  memo_clear(state);
  NARAKU_XFREE_SIZED(state->memo_chunks, state->memo_chunks_cap * sizeof(uint64_t*));
  NARAKU_XFREE_SIZED(state->memo_stack, state->memo_stack_cap * sizeof(memo_entry_t));
  NARAKU_XFREE_SIZED(state->memo_slots, state->memo_slots_cap * sizeof(memo_slot_t));
  NARAKU_XFREE_SIZED(state->memo_values, state->memo_values_cap * sizeof(size_t));
  NARAKU_XFREE_SIZED(state->memo_scratch, state->memo_scratch_cap * sizeof(size_t));
  NARAKU_XFREE_SIZED(state->choices, state->choices_cap * sizeof(choice_t));
  NARAKU_XFREE_SIZED(state->trail, state->trail_cap * sizeof(trail_t));
  NARAKU_XFREE_SIZED(state->regs, state->regs_cap * sizeof(size_t));
  for (size_t m = 0; m < 2; m++) {
    NARAKU_XFREE_SIZED(state->grapheme_bits[m], state->grapheme_bits_cap[m] * sizeof(uint64_t));
  }
  ink_pike_buffers_free(&state->pike);
  ink_dfa_free(&state->dfas[0]);
  ink_dfa_free(&state->dfas[1]);
  NARAKU_XFREE_SIZED(state, sizeof(*state));
}

// The bytes of the stacks of a state (the registers with the frames).
static size_t stack_bytes(const ink_matching_state_t* state) {
  return state->choices_cap * sizeof(choice_t) + state->trail_cap * sizeof(trail_t) + state->regs_cap * sizeof(size_t) +
         state->memo_stack_cap * sizeof(memo_entry_t);
}

// Grows the array `*items` of `*cap` items of `size` bytes, one of the stacks
// of `state`, to hold at least one more, within the limit of the stacks.
static nk_error_t grow(const ink_matching_state_t* state, void** items, size_t* cap, size_t size) {
  size_t new_cap = *cap == 0 ? INITIAL_CAP : *cap * 2;
  if (new_cap < *cap || new_cap > SIZE_MAX / size) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  // The other stack, and this one grown.
  size_t others = stack_bytes(state) - *cap * size;
  if (new_cap * size > state->stack_limit || others > state->stack_limit - new_cap * size) {
    return NK_ERR_MATCH_STACK_LIMIT_EXCEEDED;
  }
  void* grown = NARAKU_XREALLOC_SIZED(*items, new_cap * size, *cap * size);
  if (grown == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  *items = grown;
  *cap = new_cap;
  return NK_SUCCESS;
}

// ============================================================================
//
// The memo table
//
// ============================================================================

// The memo table records how the matching went from the keys of the memo
// points (`ink_memo_point_t`) that it reached: a matching that reaches a key
// again does the same. It is in chunks of 64 positions, each made when it
// is first written: the chunk `c` has a word for each key of the program,
// whose bit `pos % 64` is the record of the key at the position `pos` (from
// `64 * c`). A value of a point is in as many keys as its bits (0 for none):
//
// - 1 to `d`, for the `d` atomic groups around the point (in its
//   lookaround, if any): the matching went to the end of the atomic group
//   of the value (the outermost of those it went to the end of, from 1),
//   then failed below its beginning;
// - `d + 1`: the matching failed at the point;
// - `d + 2`: the matching went to the end of the lookaround.
//
// The keys of the points with groups are in the slots of the memo table
// instead, by their values (`memo_slot_t`).
//
// Out of the atomic groups and the lookarounds, a matching that reaches a
// key without groups again has failed from it the first time (it would have
// ended otherwise), and records it when it reaches it. The other keys are
// recorded when how the matching went from them is known: the key waits on
// the stack of the memo table (`memo_stack`). The matching from it failed
// when the matching backtracks below its height, the height of the atomic
// group when it went to the end of one; and went to the end of the
// lookaround when the matching does. The keys still waiting when the search
// ends are not recorded.
//
// So the records are of the matchings that went so on the string, whatever
// search they were in, but the keys recorded when the matching reached them
// at the end of a match, where the matching from them was not over (before
// it, on its way, they are not read again in the searches from it on). A
// search again on the same string (`ink_search_again`) from the end of the
// last match or after keeps the records but those, unless the program reads
// where the matching began; and a program without memo points in
// lookbehinds frees those before the position of a try, as it does not read
// them again.

#define MEMO_CHUNK_SHIFT 6

// What `memo_visit` found.
typedef enum {
  // The key was not recorded: it is now, or waits.
  MEMO_NEW,
  // The key was recorded (its value).
  MEMO_HIT,
  // The point is not memoized for these registers.
  MEMO_SKIP,
  // The table cannot hold a chunk: the matching does not use it any more.
  MEMO_OFF,
} memo_result_t;

// Frees the chunks of the memo table.
static void memo_clear(ink_matching_state_t* state) {
  size_t bytes = state->memo_chunk_words * sizeof(uint64_t);
  for (size_t c = state->memo_lo; c < state->memo_hi; c++) {
    if (state->memo_chunks[c] != NULL) {
      NARAKU_XFREE_SIZED(state->memo_chunks[c], bytes);
      state->memo_chunks[c] = NULL;
    }
  }
  state->memo_lo = 0;
  state->memo_hi = 0;
  if (state->memo_slots_used > 0) {
    for (size_t i = 0; i < state->memo_slots_cap; i++) {
      state->memo_slots[i].key = SIZE_MAX;
    }
    state->memo_slots_used = 0;
  }
  state->memo_values_len = 0;
  state->memo_active = false;
  state->memo_bytes = state->memo_chunks_cap * sizeof(uint64_t*) + state->memo_slots_cap * sizeof(memo_slot_t) +
                      state->memo_values_cap * sizeof(size_t) + state->memo_scratch_cap * sizeof(size_t);
  state->memo_top = 0;
}

// Makes the memo table ready for a matching by `prog` of a string of `len`
// bytes: sets `*on` if it can be used (its entries are within the limit),
// and returns an error if it cannot but must be.
static nk_error_t memo_start(ink_matching_state_t* state, const ink_program_t* prog, size_t len, bool* on) {
  *on = false;
  size_t need = (len >> MEMO_CHUNK_SHIFT) + 1;
  if (prog->memo_keys > SIZE_MAX / sizeof(uint64_t) || need > SIZE_MAX / sizeof(uint64_t*)) {
    return prog->memo_keeps ? NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED : NK_SUCCESS;
  }
  if (state->memo_chunks_cap < need) {
    if (need * sizeof(uint64_t*) > state->memo_limit) {
      return prog->memo_keeps ? NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED : NK_SUCCESS;
    }
    uint64_t** chunks =
      NARAKU_XREALLOC_SIZED(state->memo_chunks, need * sizeof(uint64_t*), state->memo_chunks_cap * sizeof(uint64_t*));
    if (chunks == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    for (size_t c = state->memo_chunks_cap; c < need; c++) {
      chunks[c] = NULL;
    }
    state->memo_chunks = chunks;
    state->memo_bytes += (need - state->memo_chunks_cap) * sizeof(uint64_t*);
    state->memo_chunks_cap = need;
  }
  state->memo_chunk_words = prog->memo_keys;
  state->memo_active = true;
  *on = true;
  return NK_SUCCESS;
}

// Makes the memo table ready for a search by `prog` on `str` from `start`
// where the matching began at `begin`: keeps the records of the last search
// if `again` and it was on the same string by the same program (with the
// same beginning, if the program reads it), and frees those it does not
// read again; or clears it.
static void memo_release_below(ink_matching_state_t* state, size_t pos);
static void memo_clear_column(ink_matching_state_t* state, size_t pos);

static void memo_begin_search(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin,
  bool again
) {
  if (
    again && state->memo_prog == prog && state->memo_str == str && state->memo_len == len &&
    (!prog->reads_begin || state->memo_begin == begin) &&
    (state->memo_open_pos == SIZE_MAX || start >= state->memo_open_pos)
  ) {
    state->memo_top = 0;
    if (start == state->memo_open_pos) {
      memo_clear_column(state, start);
    }
    if (!prog->memo_backward) {
      memo_release_below(state, start);
    }
  } else {
    memo_clear(state);
    size_t keys = prog->memo_all_keys;
    state->memo_countdown = keys == 0 || len >= SIZE_MAX / keys ? SIZE_MAX : (len + 1) * keys;
  }
  state->memo_prog = prog;
  state->memo_str = str;
  state->memo_len = len;
  state->memo_begin = begin;
}

// Notes how the search ended for the next search again: a matching that
// stopped at an error leaves keys that it did not know the matching from,
// recorded as failed, anywhere before where it stopped; a match leaves them
// at its end at most (out of the lookarounds and the atomic groups, the
// keys are recorded when the matching reaches them, and the matching does
// not read backward).
static void memo_end_search(ink_matching_state_t* state, nk_error_t err, bool matched, const ink_match_t* match) {
  if (err != NK_SUCCESS) {
    state->memo_prog = NULL;
  } else {
    state->memo_open_pos = matched ? match->captures[1] : SIZE_MAX;
  }
}

// Clears the records of the keys of the memo table at `pos`.
static void memo_clear_column(ink_matching_state_t* state, size_t pos) {
  size_t c = pos >> MEMO_CHUNK_SHIFT;
  if (c < state->memo_lo || c >= state->memo_hi || state->memo_chunks[c] == NULL) {
    return;
  }
  uint64_t* words = state->memo_chunks[c];
  uint64_t mask = ~(UINT64_C(1) << (pos & 63));
  for (size_t k = 0; k < state->memo_chunk_words; k++) {
    words[k] &= mask;
  }
}

// Frees the chunks of the memo table before the chunk of `pos`: a program
// without memo points in lookbehinds does not read them again in the tries
// from `pos` on.
static void memo_release_below(ink_matching_state_t* state, size_t pos) {
  size_t bytes = state->memo_chunk_words * sizeof(uint64_t);
  size_t end = pos >> MEMO_CHUNK_SHIFT;
  while (state->memo_lo < state->memo_hi && state->memo_lo < end) {
    if (state->memo_chunks[state->memo_lo] != NULL) {
      NARAKU_XFREE_SIZED(state->memo_chunks[state->memo_lo], bytes);
      state->memo_chunks[state->memo_lo] = NULL;
      state->memo_bytes -= bytes;
    }
    state->memo_lo++;
  }
}

// Makes the chunk `c` of the memo table, within its limit: drops the chunks
// of the first positions if the program does not keep the table.
static memo_result_t
memo_make_chunk(ink_matching_state_t* state, const ink_program_t* prog, size_t c, nk_error_t* err) {
  size_t bytes = state->memo_chunk_words * sizeof(uint64_t);
  while (bytes > state->memo_limit || state->memo_bytes > state->memo_limit - bytes) {
    if (prog->memo_keeps) {
      *err = NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED;
      return MEMO_OFF;
    }
    while (state->memo_lo < state->memo_hi && state->memo_chunks[state->memo_lo] == NULL) {
      state->memo_lo++;
    }
    if (state->memo_lo == state->memo_hi) {
      return MEMO_OFF;
    }
    NARAKU_XFREE_SIZED(state->memo_chunks[state->memo_lo], bytes);
    state->memo_chunks[state->memo_lo] = NULL;
    state->memo_bytes -= bytes;
  }
  uint64_t* chunk = NARAKU_XMALLOC(bytes);
  if (chunk == NULL) {
    *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return MEMO_OFF;
  }
  memset(chunk, 0, bytes);
  state->memo_chunks[c] = chunk;
  state->memo_bytes += bytes;
  if (state->memo_lo == state->memo_hi) {
    state->memo_lo = c;
    state->memo_hi = c + 1;
  } else if (c < state->memo_lo) {
    state->memo_lo = c;
  } else if (c >= state->memo_hi) {
    state->memo_hi = c + 1;
  }
  return MEMO_NEW;
}

// The words of the chunk of `pos`, made if it is not.
static memo_result_t
memo_chunk(ink_matching_state_t* state, const ink_program_t* prog, size_t pos, uint64_t** words, nk_error_t* err) {
  size_t c = pos >> MEMO_CHUNK_SHIFT;
  if (state->memo_chunks[c] == NULL) {
    memo_result_t made = memo_make_chunk(state, prog, c, err);
    if (made != MEMO_NEW) {
      return made;
    }
  }
  *words = state->memo_chunks[c];
  return MEMO_NEW;
}

// The value of `bits` bits of the keys from `key` at `pos` in `words`.
static uint32_t memo_read(const uint64_t* words, size_t key, uint32_t bits, size_t pos) {
  uint32_t value = 0;
  for (uint32_t j = 0; j < bits; j++) {
    value |= (uint32_t)((words[key + j] >> (pos & 63)) & 1) << j;
  }
  return value;
}

// The words of the chunk of `pos`, if it is made and the point `m` has a
// key without parts and a value of a bit (`memo_plain_keys`); otherwise
// NULL, for `memo_visit`.
static inline uint64_t*
memo_plain_words(const ink_matching_state_t* state, const ink_program_t* prog, uint32_t m, size_t pos) {
  size_t c = pos >> MEMO_CHUNK_SHIFT;
  if (prog->memo_plain_keys[m] == SIZE_MAX || c < state->memo_lo || c >= state->memo_hi) {
    return NULL;
  }
  return state->memo_chunks[c];
}

// Records the value of a key of the point `m` (the first of its bits) at
// `pos`, if it has none.
static memo_result_t memo_write(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t m,
  size_t key,
  size_t pos,
  uint32_t value,
  nk_error_t* err
) {
  uint64_t* words;
  memo_result_t got = memo_chunk(state, prog, pos, &words, err);
  if (got != MEMO_NEW) {
    return got;
  }
  uint32_t bits = prog->memo_value_bits[m];
  if (memo_read(words, key, bits, pos) == 0) {
    for (uint32_t j = 0; j < bits; j++) {
      words[key + j] |= (uint64_t)((value >> j) & 1) << (pos & 63);
    }
  }
  return MEMO_NEW;
}

// The number of the atomic groups around the point `m` (`*count`), and the
// `level`-th of them (from 1, the outermost), or `INK_NO_MEMO`.
static uint32_t memo_atomics(const ink_program_t* prog, uint32_t m, uint32_t level, uint32_t* count) {
  const ink_memo_point_t* point = &prog->memo_points[m];
  uint32_t n = 0;
  uint32_t found = INK_NO_MEMO;
  for (size_t i = point->ctx_begin; i < point->ctx_begin + point->num_ctxs; i++) {
    if (prog->memo_ctxs[i].kind == INK_MEMO_ATOMIC && ++n == level) {
      found = prog->memo_ctxs[i].index;
    }
  }
  *count = n;
  return found;
}

// The value of the key waiting in `entry` whose matching failed: at the
// point, or below the outermost atomic group it went to the end of. 0 if
// the atomic group is not around the point.
static uint32_t memo_failed_value(const ink_program_t* prog, const memo_entry_t* entry) {
  const ink_memo_point_t* point = &prog->memo_points[entry->point];
  uint32_t level = 0;
  uint32_t found = 0;
  for (size_t i = point->ctx_begin; i < point->ctx_begin + point->num_ctxs; i++) {
    if (prog->memo_ctxs[i].kind == INK_MEMO_ATOMIC) {
      level++;
      if (found == 0 && prog->memo_ctxs[i].index == entry->atomic) {
        found = level;
      }
    }
  }
  return entry->atomic == INK_NO_MEMO ? level + 1 : found;
}

// Whether `extra` more bytes of the memo table are within its limit.
static bool memo_fits(const ink_matching_state_t* state, size_t extra) {
  return extra <= state->memo_limit && state->memo_bytes <= state->memo_limit - extra;
}

// What the memo table does when it cannot hold more in its slots: the
// matching goes on without recording it, unless the program keeps the
// table.
static memo_result_t memo_full(const ink_program_t* prog, nk_error_t* err) {
  if (prog->memo_keeps) {
    *err = NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED;
    return MEMO_OFF;
  }
  return MEMO_SKIP;
}

// The hash of the key `key` at `pos` with the `nvals` values `vals`.
static uint64_t memo_hash(size_t key, size_t pos, const size_t* vals, uint32_t nvals) {
  uint64_t h = (uint64_t)key * UINT64_C(0x9E3779B97F4A7C15) ^ (uint64_t)pos * UINT64_C(0xC2B2AE3D27D4EB4F);
  for (uint32_t i = 0; i < nvals; i++) {
    h = (h ^ (uint64_t)vals[i]) * UINT64_C(0x9E3779B97F4A7C15);
    h ^= h >> 32;
  }
  return h ^ (h >> 29);
}

// The slot of the key `key` at `pos` with the `nvals` values `vals`, or the
// one it goes to.
static size_t memo_slot(const ink_matching_state_t* state, size_t key, size_t pos, const size_t* vals, uint32_t nvals) {
  size_t mask = state->memo_slots_cap - 1;
  size_t i = (size_t)memo_hash(key, pos, vals, nvals) & mask;
  for (;;) {
    const memo_slot_t* slot = &state->memo_slots[i];
    if (
      slot->key == SIZE_MAX ||
      (slot->key == key && slot->pos == pos && slot->nvals == nvals &&
       (nvals == 0 || memcmp(state->memo_values + slot->vals, vals, nvals * sizeof(size_t)) == 0))
    ) {
      return i;
    }
    i = (i + 1) & mask;
  }
}

// The slot of the key `key` at `pos` with the `nvals` values `vals`, or
// `SIZE_MAX` if it has none.
static size_t memo_find(const ink_matching_state_t* state, size_t key, size_t pos, const size_t* vals, uint32_t nvals) {
  if (state->memo_slots_cap == 0) {
    return SIZE_MAX;
  }
  size_t i = memo_slot(state, key, pos, vals, nvals);
  return state->memo_slots[i].key == SIZE_MAX ? SIZE_MAX : i;
}

// Makes the slots of the memo table hold one more (at most half of them
// used).
static memo_result_t memo_reserve_slot(ink_matching_state_t* state, const ink_program_t* prog, nk_error_t* err) {
  if (state->memo_slots_used < state->memo_slots_cap / 2) {
    return MEMO_NEW;
  }
  size_t old_cap = state->memo_slots_cap;
  size_t cap = old_cap == 0 ? 64 : 2 * old_cap;
  if (cap < old_cap || cap > SIZE_MAX / sizeof(memo_slot_t) || !memo_fits(state, cap * sizeof(memo_slot_t))) {
    return memo_full(prog, err);
  }
  memo_slot_t* slots = NARAKU_XMALLOC(cap * sizeof(memo_slot_t));
  if (slots == NULL) {
    *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return MEMO_OFF;
  }
  for (size_t i = 0; i < cap; i++) {
    slots[i].key = SIZE_MAX;
  }
  memo_slot_t* old = state->memo_slots;
  state->memo_slots = slots;
  state->memo_slots_cap = cap;
  for (size_t i = 0; i < old_cap; i++) {
    if (old[i].key != SIZE_MAX) {
      slots[memo_slot(state, old[i].key, old[i].pos, state->memo_values + old[i].vals, old[i].nvals)] = old[i];
    }
  }
  NARAKU_XFREE_SIZED(old, old_cap * sizeof(memo_slot_t));
  state->memo_bytes += cap * sizeof(memo_slot_t) - old_cap * sizeof(memo_slot_t);
  return MEMO_NEW;
}

// Grows the array `*items` of `*cap` values of the memo table to hold at
// least `need`.
static memo_result_t memo_reserve_values(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  size_t** items,
  size_t* cap,
  size_t need,
  nk_error_t* err
) {
  if (need <= *cap) {
    return MEMO_NEW;
  }
  size_t new_cap = *cap < 64 ? 64 : *cap;
  while (new_cap < need && new_cap <= SIZE_MAX / 2) {
    new_cap *= 2;
  }
  if (new_cap < need || new_cap > SIZE_MAX / sizeof(size_t) || !memo_fits(state, (new_cap - *cap) * sizeof(size_t))) {
    return memo_full(prog, err);
  }
  size_t* grown = NARAKU_XREALLOC_SIZED(*items, new_cap * sizeof(size_t), *cap * sizeof(size_t));
  if (grown == NULL) {
    *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return MEMO_OFF;
  }
  state->memo_bytes += (new_cap - *cap) * sizeof(size_t);
  *items = grown;
  *cap = new_cap;
  return MEMO_NEW;
}

// Adds `n` values to the values of the memo table: their index in `*at`.
static memo_result_t
memo_add_values(ink_matching_state_t* state, const ink_program_t* prog, size_t n, size_t* at, nk_error_t* err) {
  if (n > SIZE_MAX - state->memo_values_len) {
    return memo_full(prog, err);
  }
  memo_result_t reserved =
    memo_reserve_values(state, prog, &state->memo_values, &state->memo_values_cap, state->memo_values_len + n, err);
  if (reserved != MEMO_NEW) {
    return reserved;
  }
  *at = state->memo_values_len;
  state->memo_values_len += n;
  return MEMO_NEW;
}

// Adds a slot for the key `key` at `pos` with the `nvals` values `vals`
// (not in the values of the memo table), which has none: its index in
// `*index`.
static memo_result_t memo_insert(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  size_t key,
  size_t pos,
  const size_t* vals,
  uint32_t nvals,
  size_t* index,
  nk_error_t* err
) {
  memo_result_t reserved = memo_reserve_slot(state, prog, err);
  if (reserved != MEMO_NEW) {
    return reserved;
  }
  size_t at = 0;
  reserved = memo_add_values(state, prog, nvals, &at, err);
  if (reserved != MEMO_NEW) {
    return reserved;
  }
  if (nvals > 0) {
    memcpy(state->memo_values + at, vals, nvals * sizeof(size_t));
  }
  size_t i = memo_slot(state, key, pos, vals, nvals);
  memo_slot_t* slot = &state->memo_slots[i];
  slot->key = key;
  slot->pos = pos;
  slot->vals = at;
  slot->nvals = nvals;
  slot->value = 0;
  slot->at = SIZE_MAX;
  slot->count = 0;
  state->memo_slots_used++;
  *index = i;
  return MEMO_NEW;
}

// Records in the slot `i` the values in `caps` of the `count` groups in
// `list`, those entered after its key stamped `stamp` in `entered`, and
// those set backward in `backward`.
static memo_result_t memo_record_groups(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  size_t i,
  const size_t* list,
  size_t count,
  const size_t* entered,
  const size_t* backward,
  size_t stamp,
  const size_t* caps,
  nk_error_t* err
) {
  if (state->memo_slots[i].at != SIZE_MAX) {
    // Recorded before its chunk was dropped: the matching from the key set
    // the same groups.
    return MEMO_NEW;
  }
  size_t at;
  if (count > SIZE_MAX / 3) {
    return memo_full(prog, err);
  }
  memo_result_t added = memo_add_values(state, prog, 3 * count, &at, err);
  if (added != MEMO_NEW) {
    return added;
  }
  size_t* values = state->memo_values + at;
  for (size_t j = 0; j < count; j++) {
    size_t n = list[j];
    values[3 * j] = 4 * n + (entered[n] != stamp ? 1 : 0) + (backward[n] == stamp ? 2 : 0);
    values[3 * j + 1] = caps[2 * n];
    values[3 * j + 2] = caps[2 * n + 1];
  }
  state->memo_slots[i].at = at;
  state->memo_slots[i].count = count;
  return MEMO_NEW;
}

// The slot of the key waiting in `entry`, made if it has none (for a key
// in the bits): `SIZE_MAX` if the memo table cannot hold it.
static memo_result_t memo_entry_slot(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  const memo_entry_t* entry,
  size_t* index,
  nk_error_t* err
) {
  uint32_t nvals = 2 * prog->memo_point_groups[entry->point];
  // The values of the key are in the values of the memo table: they do not
  // move while the slot is found.
  const size_t* vals = nvals == 0 ? NULL : state->memo_values + entry->vals;
  *index = memo_find(state, entry->key, entry->pos, vals, nvals);
  if (*index != SIZE_MAX) {
    return MEMO_NEW;
  }
  if (nvals != 0) {
    return MEMO_SKIP;
  }
  return memo_insert(state, prog, entry->key, entry->pos, NULL, 0, index, err);
}

// Records the keys waiting above `height` on the stack of the memo table:
// those whose matching went to the end of the lookaround (`ended`; the
// trail up to `ttop` and the groups `caps` then), or failed.
static memo_result_t memo_settle(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  size_t height,
  bool ended,
  const trail_t* trail,
  size_t ttop,
  const size_t* caps,
  nk_error_t* err
) {
  // The groups set after the keys in the trail from `scanned` (the keys are
  // reached at heights of the trail that do not go down), in the list of
  // the last quarter of the scratch, stamped in its first quarter, those
  // entered in its second, and those set backward in its third.
  size_t scanned = ttop;
  size_t listed = 0;
  size_t groups = prog->num_captures + 1;
  if (ended) {
    state->memo_stamp++;
  }
  while (state->memo_top > height) {
    const memo_entry_t* entry = &state->memo_stack[state->memo_top - 1];
    const ink_memo_point_t* point = &prog->memo_points[entry->point];
    bool in_slot = prog->memo_point_groups[entry->point] != 0;
    uint32_t value;
    if (ended) {
      uint32_t count;
      memo_atomics(prog, entry->point, 0, &count);
      value = point->look_end == INK_NO_MEMO ? 0 : count + 2;
      if (value != 0 && point->look_captures) {
        if (state->memo_scratch_cap / 4 < groups) {
          size_t old_cap = state->memo_scratch_cap;
          memo_result_t reserved =
            memo_reserve_values(state, prog, &state->memo_scratch, &state->memo_scratch_cap, 4 * groups, err);
          if (reserved != MEMO_NEW) {
            return reserved == MEMO_SKIP ? MEMO_OFF : reserved;
          }
          for (size_t i = old_cap; i < state->memo_scratch_cap; i++) {
            state->memo_scratch[i] = 0;
          }
        }
        size_t* stamps = state->memo_scratch;
        size_t* entered = state->memo_scratch + groups;
        size_t* backward = state->memo_scratch + 2 * groups;
        size_t* list = state->memo_scratch + 3 * groups;
        for (size_t t = entry->trail; t < scanned; t++) {
          if (trail[t].kind == TRAIL_CAPTURE || trail[t].kind == TRAIL_CAPTURE_ENTER) {
            size_t n = trail[t].index;
            if (stamps[n] != state->memo_stamp) {
              stamps[n] = state->memo_stamp;
              list[listed++] = n;
            }
            if (trail[t].kind == TRAIL_CAPTURE_ENTER) {
              entered[n] = state->memo_stamp;
            } else if (trail[t].c != 0) {
              backward[n] = state->memo_stamp;
            }
          }
        }
        if (entry->trail < scanned) {
          scanned = entry->trail;
        }
        size_t i;
        memo_result_t recorded = memo_entry_slot(state, prog, entry, &i, err);
        if (recorded == MEMO_NEW) {
          recorded = memo_record_groups(state, prog, i, list, listed, entered, backward, state->memo_stamp, caps, err);
        }
        if (recorded == MEMO_SKIP) {
          value = 0;
        } else if (recorded != MEMO_NEW) {
          return recorded;
        }
      }
    } else {
      value = memo_failed_value(prog, entry);
    }
    if (value != 0) {
      if (in_slot) {
        size_t i;
        memo_result_t found = memo_entry_slot(state, prog, entry, &i, err);
        if (found == MEMO_NEW && state->memo_slots[i].value == 0) {
          state->memo_slots[i].value = value;
        } else if (found != MEMO_NEW && found != MEMO_SKIP) {
          return found;
        }
      } else {
        memo_result_t written = memo_write(state, prog, entry->point, entry->key, entry->pos, value, err);
        if (written != MEMO_NEW) {
          return written;
        }
      }
    }
    state->memo_top--;
  }
  return MEMO_NEW;
}

// Records the keys waiting on the stack of the memo table whose matching
// failed: those whose heights are above `ctop`, the height of the stack of
// the choices after a backtrack (the heights of the waiting keys do not go
// down from the bottom of the stack).
static memo_result_t
memo_settle_failed(ink_matching_state_t* state, const ink_program_t* prog, size_t ctop, nk_error_t* err) {
  size_t height = state->memo_top;
  while (height > 0 && state->memo_stack[height - 1].height > ctop) {
    height--;
  }
  return memo_settle(state, prog, height, false, NULL, 0, NULL, err);
}

// The keys waiting above `height` on the stack of the memo table: their
// matching went to the end of the atomic group `atomic`, which cuts the
// stack of the choices to `cut`.
static void memo_commit(ink_matching_state_t* state, size_t height, uint32_t atomic, size_t cut) {
  for (size_t i = height; i < state->memo_top; i++) {
    memo_entry_t* entry = &state->memo_stack[i];
    entry->atomic = atomic;
    if (cut < entry->height) {
      entry->height = cut;
    }
  }
}

// The groups that the matching from the key of the slot `i` set, for a
// matching that reaches it again (`memo_replay`): `MEMO_SKIP` if they are
// not recorded.
static memo_result_t memo_replay_of(ink_matching_state_t* state, size_t i) {
  if (i == SIZE_MAX || state->memo_slots[i].at == SIZE_MAX) {
    return MEMO_SKIP;
  }
  state->memo_replay = state->memo_slots[i].at;
  state->memo_replay_count = state->memo_slots[i].count;
  return MEMO_HIT;
}

// Reaches the key of the memo point `m` at `pos` (by the registers of the
// repetitions and the groups of the current frame), whose choice is pushed
// at `height` of the stack of the choices, and the trail at `trail`: finds
// its value (`*value`; and its groups, from `memo_replay` in the values of
// the memo table), or records it or makes it wait. Sets `*err` if it
// returns `MEMO_OFF` for an error.
static memo_result_t memo_visit(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t m,
  const size_t* counts,
  const size_t* loop_pos,
  const size_t* caps,
  const size_t* starts,
  size_t pos,
  size_t height,
  size_t trail,
  uint32_t* value,
  nk_error_t* err
) {
  const ink_memo_point_t* point = &prog->memo_points[m];
  size_t x = 0;
  for (size_t i = point->ctx_begin; i < point->ctx_begin + point->num_ctxs; i++) {
    const ink_memo_ctx_t* ctx = &prog->memo_ctxs[i];
    if (ctx->kind == INK_MEMO_COUNT) {
      size_t n = counts[ctx->index];
      x += (n < ctx->radix ? n : ctx->radix - 1) * prog->memo_strides[i];
    } else if (ctx->kind == INK_MEMO_EMPTY && loop_pos[ctx->index] == pos) {
      x += prog->memo_strides[i];
    } else if (ctx->kind == INK_MEMO_EMPTY_SKIP && loop_pos[ctx->index] == pos) {
      return MEMO_SKIP;
    }
  }
  uint32_t bits = prog->memo_value_bits[m];
  size_t key = prog->memo_bases[m] + x * bits;
  // The slot of a key with groups, and its values.
  size_t slot = SIZE_MAX;
  size_t vals_at = 0;
  if (prog->memo_point_groups[m] == 0) {
    uint64_t* words;
    memo_result_t got = memo_chunk(state, prog, pos, &words, err);
    if (got != MEMO_NEW) {
      return got;
    }
    *value = memo_read(words, key, bits, pos);
    if (*value == 0 && bits == 1) {
      words[key] |= UINT64_C(1) << (pos & 63);
      return MEMO_NEW;
    }
  } else {
    // A group not set has the value it gets at its end: where it was
    // entered.
    size_t vals[2 * INK_MEMO_MAX_GROUPS];
    uint32_t nvals = 0;
    for (size_t i = point->ctx_begin; i < point->ctx_begin + point->num_ctxs; i++) {
      const ink_memo_ctx_t* ctx = &prog->memo_ctxs[i];
      if (ctx->kind == INK_MEMO_GROUP) {
        size_t n = ctx->index;
        vals[nvals++] = caps[2 * n];
        vals[nvals++] = caps[2 * n] == INK_UNSET ? starts[n] : caps[2 * n + 1];
      }
    }
    slot = memo_find(state, key, pos, vals, nvals);
    if (slot == SIZE_MAX) {
      memo_result_t inserted = memo_insert(state, prog, key, pos, vals, nvals, &slot, err);
      if (inserted != MEMO_NEW) {
        return inserted;
      }
    }
    *value = state->memo_slots[slot].value;
    vals_at = state->memo_slots[slot].vals;
  }
  if (*value != 0) {
    if (point->look_captures) {
      uint32_t count;
      memo_atomics(prog, m, 0, &count);
      if (*value == count + 2) {
        return memo_replay_of(state, slot != SIZE_MAX ? slot : memo_find(state, key, pos, NULL, 0));
      }
    }
    return MEMO_HIT;
  }
  if (state->memo_top == state->memo_stack_cap) {
    // Out of the limit of the stacks, the matching goes on without the memo
    // table, unless the program keeps it.
    nk_error_t grown = grow(state, (void**)&state->memo_stack, &state->memo_stack_cap, sizeof(memo_entry_t));
    if (grown != NK_SUCCESS && (grown != NK_ERR_MATCH_STACK_LIMIT_EXCEEDED || prog->memo_keeps)) {
      *err = grown;
    }
    if (grown != NK_SUCCESS) {
      return MEMO_OFF;
    }
  }
  memo_entry_t* entry = &state->memo_stack[state->memo_top++];
  entry->key = key;
  entry->pos = pos;
  entry->height = height;
  entry->trail = trail;
  entry->vals = vals_at;
  entry->point = m;
  entry->atomic = INK_NO_MEMO;
  return MEMO_NEW;
}

// The layout of the registers of a program: the indices of the registers
// of the program, and in a frame.
typedef struct {
  size_t caps;
  size_t marks;
  // Two for each group: a value of the group.
  size_t virt;
  // The frame of the depth 0.
  size_t frames;
  // In a frame:
  size_t ret;
  size_t starts;
  size_t counts;
  size_t loop_pos;
  size_t loop_trail;
  size_t atomics;
  // Two for each lookaround: the height of the stack of the choices, and the
  // position.
  size_t looks;
  // `ABSENCE_REGS` for each absence operator (`ABSENCE_*`).
  size_t absences;
  // Two for each group: its range.
  size_t levels;
  size_t frame_size;
  // With the frame of the depth 0.
  size_t total;
} reg_layout_t;

// The registers of an absence operator.
enum {
  // The position where it was entered (in the trail).
  ABSENCE_ENTERED,
  // The position X is read from, and the one before it.
  ABSENCE_FROM,
  ABSENCE_PREV,
  // The nearest end of a match of X (`INK_UNSET` for none).
  ABSENCE_NEAREST,
  // The height of the stack of the choices when it was entered.
  ABSENCE_HEIGHT,
  ABSENCE_REGS
};

static bool reg_layout(const ink_program_t* prog, reg_layout_t* layout) {
  size_t groups = prog->num_captures + 1;
  size_t reps = prog->num_repeats;
  if (
    groups == 0 || groups > SIZE_MAX / 32 || reps > SIZE_MAX / 32 || prog->num_atomics > SIZE_MAX / 32 ||
    prog->num_looks > SIZE_MAX / 32 || prog->num_absences > SIZE_MAX / 32
  ) {
    return false;
  }
  layout->caps = 0;
  layout->marks = 2 * groups;
  layout->virt = layout->marks + groups;
  layout->frames = layout->virt + 2 * groups;
  layout->ret = 0;
  layout->starts = 1;
  layout->counts = layout->starts + groups;
  layout->loop_pos = layout->counts + reps;
  layout->loop_trail = layout->loop_pos + reps;
  layout->atomics = layout->loop_trail + reps;
  layout->looks = layout->atomics + 2 * prog->num_atomics;
  layout->absences = layout->looks + 3 * prog->num_looks;
  layout->levels = layout->absences + ABSENCE_REGS * prog->num_absences;
  layout->frame_size = layout->levels + 2 * groups;
  layout->total = layout->frames + layout->frame_size;
  return layout->total <= SIZE_MAX / sizeof(size_t);
}

// The registers of a frame before its depth is entered: the groups unset at
// the depth, and the heights above the bottom choice (an atomic group or a
// lookaround of any program never takes it away).
static void init_frame(const ink_program_t* prog, const reg_layout_t* layout, size_t* frame) {
  memset(frame, 0, layout->frame_size * sizeof(size_t));
  for (size_t i = 0; i < prog->num_repeats; i++) {
    frame[layout->loop_pos + i] = INK_UNSET;
  }
  for (size_t i = 0; i < prog->num_atomics; i++) {
    frame[layout->atomics + 2 * i] = 1;
  }
  for (size_t i = 0; i < prog->num_looks; i++) {
    frame[layout->looks + 3 * i] = 1;
  }
  for (size_t i = 0; i < prog->num_absences; i++) {
    frame[layout->absences + ABSENCE_REGS * i + ABSENCE_NEAREST] = INK_UNSET;
    frame[layout->absences + ABSENCE_REGS * i + ABSENCE_HEIGHT] = 1;
  }
  for (size_t i = 0; i < 2 * (prog->num_captures + 1); i++) {
    frame[layout->levels + i] = INK_UNSET;
  }
}

// ============================================================================
//
// Characters
//
// ============================================================================

// Where a search is in the prefilter of its program: the positions that it
// may try (from `low` to `last`, by the lengths of the matches), and the
// first position at or after `needle_from` where the needle of the prefilter
// (`INK_PREFILTER_LITERAL` or `INK_PREFILTER_SETS`) is, `needle_at`
// (`SIZE_MAX` for none; `needle_from` is `SIZE_MAX` before the first), with
// the last position from which it is at the least distance or more,
// `needle_limit` (`SIZE_MAX` before the first).
typedef struct {
  size_t low;
  size_t last;
  size_t needle_from;
  size_t needle_at;
  size_t needle_limit;
} prefilter_cursor_t;

// The first position at or after `from` of the string of `len` bytes where
// the needle of the prefilter of `prog` is, or `SIZE_MAX` for none (by the
// bytes alone: it may not be a boundary of the characters).
static size_t needle_find(const ink_program_t* prog, const uint8_t* str, size_t len, size_t from) {
  const ink_prefilter_t* pf = &prog->prefilter;
  const ink_bytes_t* s = &prog->strs[pf->str];
  size_t at = from;
  if (pf->kind == INK_PREFILTER_LITERAL) {
    size_t n = s->len;
    size_t k = pf->offset;
    uint8_t rare = s->bytes[k];
    while (at <= len && len - at >= n) {
      const uint8_t* found = memchr(str + at + k, rare, len - n - at + 1);
      if (found == NULL) {
        break;
      }
      at = (size_t)(found - str) - k;
      if (memcmp(str + at, s->bytes, n) == 0) {
        return at;
      }
      at++;
    }
    return SIZE_MAX;
  }
  // INK_PREFILTER_SETS
  size_t n = s->len / 32;
  const uint8_t* sets = s->bytes;
  while (at <= len && len - at >= n) {
    size_t i = 0;
    while (i < n && ((sets[32 * i + (str[at + i] >> 3)] >> (str[at + i] & 7)) & 1) != 0) {
      i++;
    }
    if (i == n) {
      return at;
    }
    if (len - at == n) {
      break;
    }
    at += prog->prefilter_shift[str[at + n]];
  }
  return SIZE_MAX;
}

// The first position at or after `from` where the needle is, by the one
// found last if it is still the first (see `prefilter_cursor_t`).
static size_t needle_after(const ink_program_t* prog, prefilter_cursor_t* cur, const uint8_t* str, size_t len, size_t from) {
  if (cur->needle_from == SIZE_MAX || from < cur->needle_from || from > cur->needle_at) {
    cur->needle_from = from;
    cur->needle_at = needle_find(prog, str, len, from);
    cur->needle_limit = cur->needle_at == SIZE_MAX ? 0 : cur->needle_at - prog->prefilter.min_distance;
  }
  return cur->needle_at;
}

// How far back from a position a search looks for a byte that begins a
// character wherever it is, to find the boundaries from there.
#define BOUNDARY_LOOKBACK 64

// The first position at or after `at` (at most `len`) whose byte `table`
// lets through, or `len`.
static inline size_t table_skip(const uint8_t* table, const uint8_t* str, size_t len, size_t at) {
  while (at < len && table[str[at]] == 0) {
    at++;
  }
  return at;
}

// The first boundary of the characters at or after `at`, from `known`, a
// boundary at or before it: from a byte that begins a character wherever it
// is, if one is near before `at`.
static size_t boundary_from(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t known,
  size_t at
) {
  if (at >= len) {
    return len;
  }
  if (prog->heads[str[at]]) {
    return at;
  }
  size_t lo = at - known > BOUNDARY_LOOKBACK ? at - BOUNDARY_LOOKBACK : known;
  for (size_t i = at; i > lo; i--) {
    if (prog->heads[str[i - 1]]) {
      known = i - 1;
      break;
    }
  }
  while (known < at) {
    known = ink_char_end(s, ascii, str, len, known);
  }
  return known;
}

// Whether a line begins at `at` (a boundary), as `^`: a newline that ends
// the string begins none.
static bool line_head_at(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t at
) {
  if (at == 0) {
    return true;
  }
  if (at == len) {
    return false;
  }
  return prog->newline_byte ? str[at - 1] == '\n' : ink_char_before(s, ascii, str, len, at) == INK_NEWLINE;
}

// The position after the first newline at or after `at` (a boundary), or
// `SIZE_MAX` for none.
static size_t next_line(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t at
) {
  if (prog->newline_byte) {
    const uint8_t* found = at < len ? memchr(str + at, '\n', len - at) : NULL;
    return found == NULL ? SIZE_MAX : (size_t)(found - str) + 1;
  }
  while (at < len) {
    size_t clen;
    uint32_t c = ink_read_char(s, ascii, str, len, at, &clen);
    at += clen;
    if (c == INK_NEWLINE) {
      return at;
    }
  }
  return SIZE_MAX;
}

// `prefilter_next` for `INK_SEARCH_NEXT_TABLE` and `INK_SEARCH_NEXT_NEEDLE`:
// the first byte that the table lets through, then the boundary at or after
// it, and the needle somewhere after it at its least distance.
static size_t prefilter_next_table(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t pos,
  prefilter_cursor_t* cur
) {
  const uint8_t* table = prog->prefilter_table;
  size_t known = pos;
  size_t at = pos < cur->low ? cur->low : pos;
  for (;;) {
    at = table_skip(table, str, len, at);
    if (at > cur->last) {
      return SIZE_MAX;
    }
    if (at == len) {
      if (table[INK_PEEK_SIZE - 1] == 0) {
        return SIZE_MAX;
      }
      break;
    }
    // The table lets through the byte, so it is 1 for a byte that begins a
    // character wherever it is (`heads`).
    if (prog->heads[str[at]]) {
      break;
    }
    known = boundary_from(prog, s, ascii, str, len, known, at);
    if (known == at) {
      break;
    }
    at = known;
  }
  if (prog->search_next == INK_SEARCH_NEXT_NEEDLE) {
    uint32_t min = prog->prefilter.min_distance;
    if (min > len - at || needle_after(prog, cur, str, len, at + min) == SIZE_MAX) {
      return SIZE_MAX;
    }
  }
  return at;
}

// The first boundary of the characters at or after `pos` (a boundary) of the
// string of `len` bytes from which the matching by `prog` may succeed by its
// prefilter, or `SIZE_MAX` for none. `\G` matches at `begin`.
static size_t prefilter_next(
  const ink_program_t* prog,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin,
  prefilter_cursor_t* cur
) {
  if (prog->search_next == INK_SEARCH_NEXT_TABLE || prog->search_next == INK_SEARCH_NEXT_NEEDLE) {
    return prefilter_next_table(prog, s, ascii, str, len, pos, cur);
  }
  const ink_prefilter_t* pf = &prog->prefilter;
  size_t limit = SIZE_MAX;
  bool needle = false;
  switch (pf->kind) {
    case INK_PREFILTER_NONE:
      break;
    case INK_PREFILTER_BEGIN_STRING:
      limit = 0;
      break;
    case INK_PREFILTER_BEGIN_MATCHING:
      // A search from after `begin` fails; one from before it is not cut.
      limit = begin;
      break;
    case INK_PREFILTER_LITERAL:
    case INK_PREFILTER_SETS:
      needle = true;
      break;
  }
  size_t known = pos;
  size_t at = pos < cur->low ? cur->low : pos;
  // Each check either lets `at` through or moves it on.
  for (;;) {
    if (at > cur->last || at > limit) {
      return SIZE_MAX;
    }
    if (needle) {
      if (pf->min_distance > len - at) {
        return SIZE_MAX;
      }
      size_t found = needle_after(prog, cur, str, len, at + pf->min_distance);
      if (found == SIZE_MAX) {
        return SIZE_MAX;
      }
      if (pf->max_distance != INK_PREFILTER_NO_BOUND && found - at > pf->max_distance) {
        at = found - pf->max_distance;
        continue;
      }
    }
    if (prog->prefilter_table[at < len ? str[at] : INK_PEEK_SIZE - 1] == 0) {
      at = table_skip(prog->prefilter_table, str, len, at + 1);
      if (at == len && prog->prefilter_table[INK_PEEK_SIZE - 1] == 0) {
        return SIZE_MAX;
      }
      continue;
    }
    size_t boundary = boundary_from(prog, s, ascii, str, len, known, at);
    known = boundary;
    if (boundary != at) {
      at = boundary;
      continue;
    }
    if ((pf->flags & INK_PREFILTER_LINE_HEAD) != 0 && !line_head_at(prog, s, ascii, str, len, at)) {
      at = next_line(prog, s, ascii, str, len, at);
      if (at == SIZE_MAX) {
        return SIZE_MAX;
      }
      known = at;
      continue;
    }
    return at;
  }
}

// Begins the prefilter of a search of the string of `len` bytes (see
// `prefilter_cursor_t`): false if no match is long enough for it.
static bool prefilter_begin(const ink_program_t* prog, size_t len, prefilter_cursor_t* cur) {
  const ink_prefilter_t* pf = &prog->prefilter;
  if (len < pf->min_len) {
    return false;
  }
  cur->last = len - pf->min_len;
  cur->low = pf->max_to_end != INK_PREFILTER_NO_BOUND && len > pf->max_to_end ? len - pf->max_to_end : 0;
  cur->needle_from = SIZE_MAX;
  cur->needle_at = SIZE_MAX;
  cur->needle_limit = SIZE_MAX;
  return true;
}

// Writes the case folding of `c` by `fold` to `out` (`NK_MAX_FOLD_LEN`
// codes), and returns the number of its codes.
static inline size_t fold_code(const nk_encoding_t* enc, const ink_fold_t* fold, uint32_t c, uint32_t* out) {
  if (c < 0x80 && fold->ascii[c] != INK_FOLD_MULTI) {
    out[0] = fold->ascii[c];
    return 1;
  }
  size_t n = nk_encoding_fold(enc, fold->mode, fold->case_fold, c, out);
  if (n == 0) {
    // Not for the case foldings of a program (the verifier checks them).
    out[0] = c;
    n = 1;
  }
  return n;
}

static inline bool codes_equal(const uint32_t* a, const uint32_t* b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

// Whether the codes `a` are those of `b` in the reverse order.
static inline bool codes_reversed(const uint32_t* a, const uint32_t* b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (a[i] != b[n - 1 - i]) {
      return false;
    }
  }
  return true;
}

// The cache of the boundaries of the grapheme clusters of the string of `len`
// bytes by the charset of `m`, made at its first question in a matching
// (`ready`): with the storage for all the positions of the string.
static nk_error_t
grapheme_cache(ink_matching_state_t* st, nk_charset_mode_t m, size_t len, bool* ready, nk_grapheme_cache_t** out) {
  if (!ready[m]) {
    size_t words = len / 64 + 1;
    if (st->grapheme_bits_cap[m] < words) {
      if (words > SIZE_MAX / sizeof(uint64_t)) {
        return NK_ERR_MEMORY_ALLOCATION_FAILED;
      }
      uint64_t* bits = NARAKU_XREALLOC_SIZED(
        st->grapheme_bits[m],
        words * sizeof(uint64_t),
        st->grapheme_bits_cap[m] * sizeof(uint64_t)
      );
      if (bits == NULL) {
        return NK_ERR_MEMORY_ALLOCATION_FAILED;
      }
      st->grapheme_bits[m] = bits;
      st->grapheme_bits_cap[m] = words;
    }
    nk_grapheme_cache_init(&st->graphemes[m], st->grapheme_bits[m], st->grapheme_bits_cap[m]);
    ready[m] = true;
  }
  *out = &st->graphemes[m];
  return NK_SUCCESS;
}

// ============================================================================
//
// Back references
//
// ============================================================================

// Reads at `*pos` the string from `begin` to `end` (a group), and moves
// `*pos` after it; returns whether it is there. In any program, a group may
// end before it begins: then it is read as a long string, which is not there.
static inline bool read_ref(const uint8_t* str, size_t len, size_t begin, size_t end, size_t* pos) {
  size_t m = end - begin;
  if (len - *pos < m || memcmp(str + *pos, str + begin, m) != 0) {
    return false;
  }
  *pos += m;
  return true;
}

// The same, backward: the string that ends at `*pos`, from a boundary of the
// characters.
static inline bool read_ref_back(
  nk_scheme_t s,
  bool back_bytes_aligned,
  const uint8_t* str,
  size_t len,
  size_t begin,
  size_t end,
  size_t* pos
) {
  size_t m = end - begin;
  if (
    *pos < m || memcmp(str + *pos - m, str + begin, m) != 0 ||
    (m != 0 && !back_bytes_aligned && nk_scheme_char_head_inline(s, str, len, *pos - m) != *pos - m)
  ) {
    return false;
  }
  *pos -= m;
  return true;
}

// Reads at `*pos` the characters whose case foldings are those of the
// characters from `begin` to `end`: as many codes of the group as the case
// folding of each character read must be those of the character. `want`
// keeps the codes of the group not yet compared: fewer than those of a
// character read, with those of one more of the group.
static inline bool read_ref_fold(
  const nk_encoding_t* enc,
  const ink_fold_t* fold,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t at,
  size_t end,
  size_t* pos
) {
  size_t p = *pos;
  uint32_t want[2 * NK_MAX_FOLD_LEN];
  size_t wn = 0;
  while (wn > 0 || at < end) {
    if (p >= len) {
      return false;
    }
    size_t clen;
    uint32_t got[NK_MAX_FOLD_LEN];
    size_t gn = fold_code(enc, fold, ink_read_char(s, ascii, str, len, p, &clen), got);
    while (wn < gn && at < end) {
      size_t glen;
      wn += fold_code(enc, fold, ink_read_char(s, ascii, str, len, at, &glen), want + wn);
      at += glen;
    }
    if (wn < gn || !codes_equal(want, got, gn)) {
      return false;
    }
    wn -= gn;
    memmove(want, want + gn, wn * sizeof(uint32_t));
    p += clen;
  }
  *pos = p;
  return true;
}

// The same, backward: from the ends, with `want` in the reverse order.
static inline bool read_ref_fold_back(
  const nk_encoding_t* enc,
  const ink_fold_t* fold,
  nk_scheme_t s,
  bool ascii,
  const uint8_t* str,
  size_t len,
  size_t begin,
  size_t at,
  size_t* pos
) {
  size_t p = *pos;
  uint32_t want[2 * NK_MAX_FOLD_LEN];
  size_t wn = 0;
  while (wn > 0 || at > begin) {
    if (p == 0) {
      return false;
    }
    size_t head;
    uint32_t got[NK_MAX_FOLD_LEN];
    size_t gn = fold_code(enc, fold, ink_char_before_at(s, ascii, str, len, p, &head), got);
    while (wn < gn && at > begin) {
      size_t ghead;
      uint32_t folded[NK_MAX_FOLD_LEN];
      size_t fn = fold_code(enc, fold, ink_char_before_at(s, ascii, str, len, at, &ghead), folded);
      for (size_t i = 0; i < fn; i++) {
        want[wn + i] = folded[fn - 1 - i];
      }
      wn += fn;
      at = ghead;
    }
    if (wn < gn || !codes_reversed(want, got, gn)) {
      return false;
    }
    wn -= gn;
    memmove(want, want + gn, wn * sizeof(uint32_t));
    p = head;
  }
  *pos = p;
  return true;
}

// ============================================================================
//
// The machine
//
// ============================================================================

typedef enum {
  RUN_MATCH,
  RUN_NO_MATCH,
} run_result_t;

#define ARG(NAME, OPERAND) (pc->args[INK_ARG_##NAME##_##OPERAND])

// Runs the program from `start`, and, with `cursor` (a search, where it is
// in the prefilter), from each boundary of the characters after it that the
// prefilter of the program does not rule out (`prefilter_next`), until a
// match. On a match, the registers of the
// groups hold the match, and `*matched_at` is the position it was tried
// from.
//
// Each try begins with a bottom choice (SEARCH_NEXT or NO_MATCH, after the
// instructions of the program) on the stack of the choices: coming back to
// it undoes all the changes of the registers of the try, so the next try
// begins with the registers as the first one, without setting them again.
// The registers are only read after they are set in the programs of the
// compiler; in any other program, a register read before it is set holds its
// first value, whatever the position of the try.
// GCC hoists the computations that begin the instructions into the dispatch
// that they share (code hoisting, and the partial redundancy elimination of
// GCSE), which is then too large to be copied back into each instruction:
// all of them go through one indirect jump, whose targets are predicted
// badly. Both are turned off for the loop of the virtual machine (code
// hoisting is from GCC 7).
#if defined(__GNUC__) && !defined(__clang__) && __GNUC__ >= 7
#define VM_LOOP_ATTRIBUTES __attribute__((optimize("no-code-hoisting", "no-gcse")))
#else
#define VM_LOOP_ATTRIBUTES
#endif
VM_LOOP_ATTRIBUTES static nk_error_t run(
  const ink_program_t* prog,
  ink_matching_state_t* st,
  const reg_layout_t* layout,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  prefilter_cursor_t* cursor,
  size_t* matched_at,
  run_result_t* result
) {
  const nk_encoding_t* enc = prog->enc;
  nk_scheme_t s = enc->scheme;
  uint32_t scheme_flags = nk_scheme_info(s)->flags;
  bool ascii = (scheme_flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  // Whether bytes that end at a boundary of the characters and are those of
  // whole characters begin at a boundary too (not so where a byte of a
  // character can be the last byte of another, as in Shift_JIS).
  bool back_bytes_aligned = (scheme_flags & (NK_SCHEME_FLAG_SELF_SYNC | NK_SCHEME_FLAG_FIXED_WIDTH)) != 0;
  const ink_insn_t* insns = prog->insns;
  const ink_insn_t* pc = insns;
  const uint32_t bottom = (uint32_t)prog->num_insns + (cursor != NULL ? 0 : 1);
  size_t pos = start;
  // The registers, and those of the current frame: the frame of the depth
  // `depth` at `frame`. The frames up to the depth `frames_ready` (not
  // included) have been initialized.
  size_t frame = layout->frames;
  size_t depth = 0;
  size_t frames_ready = 1;
  // The registers but the captures, and those of the frame (`fp`), are
  // found from where they begin where they are used, so that fewer locals
  // live through the loop.
  size_t* regs;
  size_t* caps;
  size_t* fp;
#define REGS(name) (regs + layout->name)
#define FRAME(name) (fp + layout->name)
#define LOAD_REGS()             \
  do {                          \
    regs = st->regs;            \
    caps = regs + layout->caps; \
    LOAD_FRAME();               \
  } while (0)
#define LOAD_FRAME()   \
  do {                 \
    fp = regs + frame; \
  } while (0)
  LOAD_REGS();
  // The groups seen in the check of an empty iteration: those marked with
  // `mark`, a new value for each check.
  size_t mark = 0;
  // The stacks, in locals: a store to a register or a stack cannot change
  // them.
  choice_t* choices = st->choices;
  size_t choices_cap = st->choices_cap;
  trail_t* trail = st->trail;
  size_t trail_cap = st->trail_cap;
  size_t ctop = 0;
  size_t ttop = 0;
  size_t steps_left = st->step_limit;
  nk_error_t err = NK_SUCCESS;
  // Whether the memo points are memoized. The visits of the instructions
  // that may be memo points count `memo_countdown` down: with
  // `INK_MEMO_AUTO`, the memo points are memoized after the visits of the
  // countdown of the state (`ink_matching_state_t`); and while they are, it
  // is 0, so that each visit looks up the memo table.
  bool memo_on = false;
  bool memo_counting = false;
  size_t memo_countdown = SIZE_MAX;
  if (prog->memo_all_keys > 0) {
    // A search again goes on with the memo table of the last one, if it was
    // used.
    if (st->memo_mode == INK_MEMO_ALWAYS || (st->memo_mode == INK_MEMO_AUTO && st->memo_active)) {
      bool on;
      if ((err = memo_start(st, prog, len, &on)) != NK_SUCCESS) {
        return err;
      }
      memo_on = on;
      memo_countdown = on ? 0 : SIZE_MAX;
    } else if (st->memo_mode == INK_MEMO_AUTO) {
      memo_counting = true;
      memo_countdown = st->memo_countdown;
    }
  }
  // Whether the cache of the boundaries of the grapheme clusters by each
  // mode is made for the string.
  bool grapheme_ready[2] = {false, false};
  nk_grapheme_cache_t* graphemes;

  for (size_t i = 0; i < 2 * (prog->num_captures + 1); i++) {
    caps[i] = INK_UNSET;
  }
  for (size_t i = 0; i <= prog->num_captures; i++) {
    REGS(marks)[i] = 0;
  }
  init_frame(prog, layout, regs + frame);

#define UNLIKELY(cond) (!NARAKU_LIKELY(!(cond)))
#define PUSH_BOTTOM(target, at)                                                                       \
  do {                                                                                                \
    if (UNLIKELY(ctop == choices_cap)) {                                                              \
      if ((err = grow(st, (void**)&st->choices, &st->choices_cap, sizeof(choice_t))) != NK_SUCCESS) { \
        goto error;                                                                                   \
      }                                                                                               \
      choices = st->choices;                                                                          \
      choices_cap = st->choices_cap;                                                                  \
    }                                                                                                 \
    choices[ctop].pc = (target);                                                                      \
    choices[ctop].pos = (at);                                                                         \
    choices[ctop].trail = ttop;                                                                       \
    ctop++;                                                                                           \
  } while (0)

// Each choice pushed is a step: a backtrack comes back to one. The bottom
// choice of a try is not (the tries of a search are as many as the
// positions).
#define PUSH_CHOICE(target, at)  \
  do {                           \
    STEP();                      \
    PUSH_BOTTOM((target), (at)); \
  } while (0)

#define PUSH_TRAIL(k, i, va, vb, vc)                                                             \
  do {                                                                                           \
    if (UNLIKELY(ttop == trail_cap)) {                                                           \
      if ((err = grow(st, (void**)&st->trail, &st->trail_cap, sizeof(trail_t))) != NK_SUCCESS) { \
        goto error;                                                                              \
      }                                                                                          \
      trail = st->trail;                                                                         \
      trail_cap = st->trail_cap;                                                                 \
    }                                                                                            \
    trail[ttop].kind = (k);                                                                      \
    trail[ttop].index = (i);                                                                     \
    trail[ttop].a = (va);                                                                        \
    trail[ttop].b = (vb);                                                                        \
    trail[ttop].c = (vc);                                                                        \
    ttop++;                                                                                      \
  } while (0)

#if VM_THREADED
#define INSN_LABEL(NAME, name, n, k0, k1, k2) &&L_##NAME,
  static const void* const labels[INK_OP_ALL_COUNT] = {INK_INSNS(INSN_LABEL)};
#undef INSN_LABEL
#define INSN(NAME) L_##NAME:
#define DISPATCH() goto* labels[pc->op]
#define VM_BEGIN {
#define VM_END }
#else
#define INSN(NAME) case INK_OP_##NAME:
#define DISPATCH() goto dispatch
#define VM_BEGIN \
  dispatch:      \
  switch (pc->op) {
#define VM_END \
  default:     \
    goto fail; \
    }
#endif
// A step: a push of a choice, or a move to a label (which may be backward).
#define STEP()                         \
  do {                                 \
    if (UNLIKELY(steps_left-- == 0)) { \
      goto step_limit;                 \
    }                                  \
  } while (0)
// The countdown of `INK_MEMO_AUTO` left, for a search again.
#define SAVE_COUNTDOWN()                   \
  do {                                     \
    if (memo_counting && !memo_on) {       \
      st->memo_countdown = memo_countdown; \
    }                                      \
  } while (0)
#define NEXT()  \
  do {          \
    pc++;       \
    DISPATCH(); \
  } while (0)
// At an instruction that may be a memo point, before its choice: when the
// countdown is over or the memo table is used (`memo_countdown` is 0), the
// visit is done at `memo_visit`.
#define MEMO_VISIT()                       \
  do {                                     \
    if (UNLIKELY(memo_countdown-- == 0)) { \
      goto memo_visit;                     \
    }                                      \
  } while (0)
// The keys waiting above `height` on the stack of the memo table are
// recorded: their matching failed, or went to the end of the lookaround
// (`ended`).
#define MEMO_SETTLE(height, ended)                                                                            \
  do {                                                                                                        \
    if (UNLIKELY(memo_on) && memo_settle(st, prog, (height), (ended), trail, ttop, caps, &err) == MEMO_OFF) { \
      if (err != NK_SUCCESS) {                                                                                \
        goto error;                                                                                           \
      }                                                                                                       \
      memo_on = false;                                                                                        \
      memo_countdown = SIZE_MAX;                                                                              \
      st->memo_top = 0;                                                                                       \
    }                                                                                                         \
  } while (0)

  PUSH_BOTTOM(bottom, start);
  DISPATCH();
  VM_BEGIN

  INSN(MATCH) {
    if (caps[0] == INK_UNSET) {
      caps[0] = start;
    }
    caps[1] = pos;
    *matched_at = start;
    *result = RUN_MATCH;
    SAVE_COUNTDOWN();
    return NK_SUCCESS;
  }

  INSN(FAIL) {
    goto fail;
  }

  INSN(JUMP) {
    STEP();
    pc = insns + ARG(JUMP, TARGET);
    DISPATCH();
  }

  INSN(PUSH) {
    MEMO_VISIT();
    PUSH_CHOICE(ARG(PUSH, TARGET), pos);
    NEXT();
  }

  // Visits the memo table at each iteration, as the head of the loop.
  INSN(LOOP_SET) {
    MEMO_VISIT();
    const uint8_t* table = prog->strs[ARG(LOOP_SET, PEEK)].bytes;
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if ((ways & 1) != 0 && pos < len) {
      size_t clen;
      uint32_t c = ink_read_char(s, ascii, str, len, pos, &clen);
      if (ink_set_has(&prog->sets[ARG(LOOP_SET, SET)], c)) {
        if (ways == 3) {
          PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
        } else {
          STEP();
        }
        pos += clen;
        DISPATCH();
      }
    }
    if ((ways & 2) != 0) {
      NEXT();
    }
    goto fail;
  }

  // Visits the memo table whichever way it goes on: a loop whose head goes
  // on one way is still reached at each position once.
  INSN(SPLIT_PEEK) {
    MEMO_VISIT();
    const uint8_t* table = prog->strs[ARG(SPLIT_PEEK, PEEK)].bytes;
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if (ways == 3) {
      PUSH_CHOICE(ARG(SPLIT_PEEK, TARGET), pos);
      NEXT();
    }
    if (ways == 1) {
      NEXT();
    }
    if (ways == 0) {
      goto fail;
    }
    STEP();
    pc = insns + ARG(SPLIT_PEEK, TARGET);
    DISPATCH();
  }

  // As SPLIT_PEEK: the head of a loop, after its body.
  INSN(LOOP_PEEK) {
    MEMO_VISIT();
    const uint8_t* table = prog->strs[ARG(LOOP_PEEK, PEEK)].bytes;
    uint8_t ways = table[pos < len ? str[pos] : INK_PEEK_SIZE - 1];
    if (ways == 3) {
      PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
    } else if (ways == 2) {
      NEXT();
    } else if (ways == 0) {
      goto fail;
    } else {
      STEP();
    }
    pc = insns + ARG(LOOP_PEEK, TARGET);
    DISPATCH();
  }

  INSN(STR) {
    // Not empty (the verifier says so): the first byte before the call.
    const ink_bytes_t* bytes = &prog->strs[ARG(STR, STR)];
    size_t n = bytes->len;
    if (
      len - pos < n || str[pos] != bytes->bytes[0] || (n > 1 && memcmp(str + pos + 1, bytes->bytes + 1, n - 1) != 0)
    ) {
      goto fail;
    }
    pos += n;
    NEXT();
  }

  INSN(SET) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    uint32_t c = ink_read_char(s, ascii, str, len, pos, &clen);
    if (!ink_set_has(&prog->sets[ARG(SET, SET)], c)) {
      goto fail;
    }
    pos += clen;
    NEXT();
  }

  INSN(ANY) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    ink_read_char(s, ascii, str, len, pos, &clen);
    pos += clen;
    NEXT();
  }

  INSN(ANY_BUT_NEWLINE) {
    if (pos >= len) {
      goto fail;
    }
    size_t clen;
    if (ink_read_char(s, ascii, str, len, pos, &clen) == INK_NEWLINE) {
      goto fail;
    }
    pos += clen;
    NEXT();
  }

  // The characters are read one by one, and the case folding of each must be
  // the next codes of the string.
  INSN(STR_FOLD) {
    const ink_codes_t* target = &prog->fold_strs[ARG(STR_FOLD, STR)];
    const ink_fold_t* fold = &prog->folds[ARG(STR_FOLD, FOLD)];
    size_t k = 0;
    do {
      if (pos >= len) {
        goto fail;
      }
      size_t clen;
      uint32_t folded[NK_MAX_FOLD_LEN];
      size_t n = fold_code(enc, fold, ink_read_char(s, ascii, str, len, pos, &clen), folded);
      if (n > target->len - k || !codes_equal(target->codes + k, folded, n)) {
        goto fail;
      }
      k += n;
      pos += clen;
    } while (k < target->len);
    NEXT();
  }

  INSN(GRAPHEME_CLUSTER) {
    if (pos >= len) {
      goto fail;
    }
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(GRAPHEME_CLUSTER, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    pos = nk_encoding_grapheme_next_boundary(enc, m, str, len, pos, graphemes);
    NEXT();
  }

  INSN(STR_BACK) {
    const ink_bytes_t* bytes = &prog->strs[ARG(STR_BACK, STR)];
    size_t n = bytes->len;
    if (
      pos < n || str[pos - n] != bytes->bytes[0] ||
      (n > 1 && memcmp(str + pos - n + 1, bytes->bytes + 1, n - 1) != 0) ||
      (!back_bytes_aligned && nk_scheme_char_head_inline(s, str, len, pos - n) != pos - n)
    ) {
      goto fail;
    }
    pos -= n;
    NEXT();
  }

  INSN(STR_FOLD_BACK) {
    const ink_codes_t* target = &prog->fold_strs[ARG(STR_FOLD_BACK, STR)];
    const ink_fold_t* fold = &prog->folds[ARG(STR_FOLD_BACK, FOLD)];
    // The codes of the string left to read, from its end.
    size_t k = target->len;
    do {
      if (pos == 0) {
        goto fail;
      }
      size_t head;
      uint32_t folded[NK_MAX_FOLD_LEN];
      size_t n = fold_code(enc, fold, ink_char_before_at(s, ascii, str, len, pos, &head), folded);
      if (n > k || !codes_equal(target->codes + k - n, folded, n)) {
        goto fail;
      }
      k -= n;
      pos = head;
    } while (k > 0);
    NEXT();
  }

  INSN(GRAPHEME_CLUSTER_BACK) {
    if (pos == 0) {
      goto fail;
    }
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(GRAPHEME_CLUSTER_BACK, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    pos = nk_encoding_grapheme_prev_boundary(enc, m, str, len, pos, graphemes);
    NEXT();
  }

  INSN(SET_BACK) {
    if (pos == 0) {
      goto fail;
    }
    size_t head;
    uint32_t c = ink_char_before_at(s, ascii, str, len, pos, &head);
    if (!ink_set_has(&prog->sets[ARG(SET_BACK, SET)], c)) {
      goto fail;
    }
    pos = head;
    NEXT();
  }

  INSN(ANY_BACK) {
    if (pos == 0) {
      goto fail;
    }
    pos = nk_scheme_char_head_inline(s, str, len, pos - 1);
    NEXT();
  }

  INSN(ANY_BUT_NEWLINE_BACK) {
    if (pos == 0) {
      goto fail;
    }
    size_t head;
    if (ink_char_before_at(s, ascii, str, len, pos, &head) == INK_NEWLINE) {
      goto fail;
    }
    pos = head;
    NEXT();
  }

  INSN(BEGIN_LINE) {
    // A newline that ends the string begins no line.
    if (pos != 0 && (pos == len || ink_char_before(s, ascii, str, len, pos) != INK_NEWLINE)) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_LINE) {
    size_t clen;
    if (pos != len && ink_read_char(s, ascii, str, len, pos, &clen) != INK_NEWLINE) {
      goto fail;
    }
    NEXT();
  }

  INSN(BEGIN_STRING) {
    if (pos != 0) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_STRING) {
    if (pos != len) {
      goto fail;
    }
    NEXT();
  }

  INSN(END_STRING_LOOSE) {
    if (pos != len) {
      size_t clen;
      if (ink_read_char(s, ascii, str, len, pos, &clen) != INK_NEWLINE || pos + clen != len) {
        goto fail;
      }
    }
    NEXT();
  }

  INSN(BEGIN_MATCHING) {
    if (pos != begin_of_matching) {
      goto fail;
    }
    NEXT();
  }

  INSN(PEEK) {
    const uint8_t* table = prog->strs[ARG(PEEK, PEEK)].bytes;
    if ((table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] & 1) == 0) {
      goto fail;
    }
    NEXT();
  }

  INSN(WORD_BOUNDARY) {
    if (!ink_word_boundary(&prog->sets[ARG(WORD_BOUNDARY, WORD)], s, ascii, str, len, pos)) {
      goto fail;
    }
    NEXT();
  }

  INSN(NOT_WORD_BOUNDARY) {
    if (ink_word_boundary(&prog->sets[ARG(NOT_WORD_BOUNDARY, WORD)], s, ascii, str, len, pos)) {
      goto fail;
    }
    NEXT();
  }

  INSN(GRAPHEME_BOUNDARY) {
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(GRAPHEME_BOUNDARY, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    if (!nk_encoding_grapheme_is_boundary(enc, m, str, len, pos, graphemes)) {
      goto fail;
    }
    NEXT();
  }

  INSN(NOT_GRAPHEME_BOUNDARY) {
    nk_charset_mode_t m = (nk_charset_mode_t)ARG(NOT_GRAPHEME_BOUNDARY, MODE);
    if ((err = grapheme_cache(st, m, len, grapheme_ready, &graphemes)) != NK_SUCCESS) {
      goto error;
    }
    if (nk_encoding_grapheme_is_boundary(enc, m, str, len, pos, graphemes)) {
      goto fail;
    }
    NEXT();
  }

  INSN(CAPTURE_BEGIN) {
    uint32_t n = ARG(CAPTURE_BEGIN, GROUP);
    PUSH_TRAIL(TRAIL_CAPTURE_ENTER, n, caps[2 * n], caps[2 * n + 1], FRAME(starts)[n]);
    caps[2 * n] = INK_UNSET;
    caps[2 * n + 1] = INK_UNSET;
    FRAME(starts)[n] = pos;
    NEXT();
  }

  // A group set is also set at the depth, if a program reads the values
  // of the depths.
#define SET_LEVEL(n)                                                                     \
  do {                                                                                   \
    if (prog->has_levels) {                                                              \
      PUSH_TRAIL(TRAIL_LEVEL, n, FRAME(levels)[2 * (n)], FRAME(levels)[2 * (n) + 1], 0); \
      FRAME(levels)[2 * (n)] = caps[2 * (n)];                                            \
      FRAME(levels)[2 * (n) + 1] = caps[2 * (n) + 1];                                    \
    }                                                                                    \
  } while (0)

  INSN(CAPTURE_END) {
    uint32_t n = ARG(CAPTURE_END, GROUP);
    PUSH_TRAIL(TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], 0);
    caps[2 * n] = FRAME(starts)[n];
    caps[2 * n + 1] = pos;
    SET_LEVEL(n);
    NEXT();
  }

  INSN(KEEP) {
    PUSH_TRAIL(TRAIL_CAPTURE, 0, caps[0], caps[1], 0);
    caps[0] = pos;
    NEXT();
  }

  INSN(CAPTURE_END_BACK) {
    uint32_t n = ARG(CAPTURE_END_BACK, GROUP);
    PUSH_TRAIL(TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], 1);
    caps[2 * n] = pos;
    caps[2 * n + 1] = FRAME(starts)[n];
    SET_LEVEL(n);
    NEXT();
  }
#undef SET_LEVEL

  // The back references: each group of the list in turn, until one is set
  // and its string is read.
#define BACK_REF_INSN(NAME, READ)                                       \
  INSN(NAME) {                                                          \
    const ink_groups_t* groups = &prog->group_lists[ARG(NAME, GROUPS)]; \
    for (size_t i = 0; i < groups->len; i++) {                          \
      size_t* cap = &caps[2 * groups->nums[i]];                         \
      size_t next_ = pos;                                               \
      if (cap[0] != INK_UNSET && (READ)) {                              \
        pos = next_;                                                    \
        NEXT();                                                         \
      }                                                                 \
    }                                                                   \
    goto fail;                                                          \
  }

  BACK_REF_INSN(BACK_REF, read_ref(str, len, cap[0], cap[1], &next_))
  BACK_REF_INSN(BACK_REF_BACK, read_ref_back(s, back_bytes_aligned, str, len, cap[0], cap[1], &next_))
  BACK_REF_INSN(
    BACK_REF_FOLD,
    read_ref_fold(enc, &prog->folds[ARG(BACK_REF_FOLD, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_)
  )
  BACK_REF_INSN(
    BACK_REF_FOLD_BACK,
    read_ref_fold_back(enc, &prog->folds[ARG(BACK_REF_FOLD_BACK, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_)
  )
#undef BACK_REF_INSN

  // The back references with a level: the groups set at the depth `depth +
  // level`, if the calls have gone as deep.
#define LEVELS_AT(LEVEL)                                                                                         \
  (((int64_t)depth + (int32_t)(LEVEL) >= 0 && (int64_t)depth + (int32_t)(LEVEL) < (int64_t)frames_ready)         \
     ? regs + layout->frames + (size_t)((int64_t)depth + (int32_t)(LEVEL)) * layout->frame_size + layout->levels \
     : NULL)
#define BACK_REF_LEVEL_INSN(NAME, READ)                                 \
  INSN(NAME) {                                                          \
    const ink_groups_t* groups = &prog->group_lists[ARG(NAME, GROUPS)]; \
    size_t* at_level = LEVELS_AT(ARG(NAME, LEVEL));                     \
    for (size_t i = 0; at_level != NULL && i < groups->len; i++) {      \
      size_t* cap = &at_level[2 * groups->nums[i]];                     \
      size_t next_ = pos;                                               \
      if (cap[0] != INK_UNSET && (READ)) {                              \
        pos = next_;                                                    \
        NEXT();                                                         \
      }                                                                 \
    }                                                                   \
    goto fail;                                                          \
  }

  BACK_REF_LEVEL_INSN(BACK_REF_LEVEL, read_ref(str, len, cap[0], cap[1], &next_))
  BACK_REF_LEVEL_INSN(BACK_REF_LEVEL_BACK, read_ref_back(s, back_bytes_aligned, str, len, cap[0], cap[1], &next_))
  BACK_REF_LEVEL_INSN(
    BACK_REF_LEVEL_FOLD,
    read_ref_fold(enc, &prog->folds[ARG(BACK_REF_LEVEL_FOLD, FOLD)], s, ascii, str, len, cap[0], cap[1], &next_)
  )
  BACK_REF_LEVEL_INSN(
    BACK_REF_LEVEL_FOLD_BACK,
    read_ref_fold_back(
      enc,
      &prog->folds[ARG(BACK_REF_LEVEL_FOLD_BACK, FOLD)],
      s,
      ascii,
      str,
      len,
      cap[0],
      cap[1],
      &next_
    )
  )
#undef BACK_REF_LEVEL_INSN

  INSN(JUMP_IF_SET_LEVEL) {
    size_t* at_level = LEVELS_AT(ARG(JUMP_IF_SET_LEVEL, LEVEL));
    if (at_level == NULL || at_level[2 * ARG(JUMP_IF_SET_LEVEL, GROUP)] == INK_UNSET) {
      NEXT();
    }
    STEP();
    pc = insns + ARG(JUMP_IF_SET_LEVEL, TARGET);
    DISPATCH();
  }
#undef LEVELS_AT

  // The absence operators. Each position X is read from (forward, from the
  // position where the operator was entered) is a step: X is read from it
  // every way, and the nearest end of its matches is kept. A match from a
  // later position ends at that position or after it, so the steps end at
  // the nearest end. The registers but the position where it was entered
  // are not in the trail: they are read only while X is read, and an
  // absence operator is not in its X (a call enters another frame).
  INSN(ABSENCE_BEGIN) {
    size_t* a = &FRAME(absences)[ABSENCE_REGS * ARG(ABSENCE_BEGIN, ABSENCE)];
    PUSH_TRAIL(TRAIL_ABSENCE, ARG(ABSENCE_BEGIN, ABSENCE), a[ABSENCE_ENTERED], 0, 0);
    a[ABSENCE_ENTERED] = pos;
    a[ABSENCE_FROM] = pos;
    a[ABSENCE_PREV] = pos;
    a[ABSENCE_NEAREST] = INK_UNSET;
    a[ABSENCE_HEIGHT] = ctop;
    PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
    pc = insns + ARG(ABSENCE_BEGIN, BODY);
    DISPATCH();
  }

  // X matched. A match that ends where X began is the nearest from there:
  // the other ways from there are not tried.
#define ABSENCE_MATCHED_INSN(NAME, NEARER)                           \
  INSN(NAME) {                                                       \
    size_t* a = &FRAME(absences)[ABSENCE_REGS * ARG(NAME, ABSENCE)]; \
    if (a[ABSENCE_NEAREST] == INK_UNSET || (NEARER)) {               \
      a[ABSENCE_NEAREST] = pos;                                      \
    }                                                                \
    if (pos == a[ABSENCE_FROM] && a[ABSENCE_HEIGHT] < ctop) {        \
      ctop = a[ABSENCE_HEIGHT] + 1;                                  \
    }                                                                \
    goto fail;                                                       \
  }

  ABSENCE_MATCHED_INSN(ABSENCE_MATCHED, pos < a[ABSENCE_NEAREST])
  ABSENCE_MATCHED_INSN(ABSENCE_MATCHED_BACK, pos > a[ABSENCE_NEAREST])
#undef ABSENCE_MATCHED_INSN

  // X was read every way from a position. The next position is read from
  // if a match from it may end nearer. Otherwise, the ranges that contain no
  // match end before the nearest end (`end` the longest one): it fails if
  // the nearest end is where the operator was entered.
#define ABSENCE_STEP_INSN(NAME, MORE, NEXT_POS, NEARER)              \
  INSN(NAME) {                                                       \
    STEP();                                                          \
    size_t* a = &FRAME(absences)[ABSENCE_REGS * ARG(NAME, ABSENCE)]; \
    size_t from = a[ABSENCE_FROM];                                   \
    size_t nearest = a[ABSENCE_NEAREST];                             \
    if (nearest != from && (MORE)) {                                 \
      size_t next = (NEXT_POS);                                      \
      if (nearest == INK_UNSET || (NEARER)) {                        \
        a[ABSENCE_PREV] = from;                                      \
        a[ABSENCE_FROM] = next;                                      \
        PUSH_CHOICE((uint32_t)(pc - insns), pos);                    \
        pos = next;                                                  \
        pc = insns + ARG(NAME, BODY);                                \
        DISPATCH();                                                  \
      }                                                              \
    }                                                                \
    size_t end = from;                                               \
    if (nearest == from) {                                           \
      if (from == a[ABSENCE_ENTERED]) {                              \
        goto fail;                                                   \
      }                                                              \
      end = a[ABSENCE_PREV];                                         \
    }                                                                \
    if (end != a[ABSENCE_ENTERED]) {                                 \
      PUSH_CHOICE((uint32_t)(pc - insns) + 1, end);                  \
    }                                                                \
    pos = end;                                                       \
    pc += 2;                                                         \
    DISPATCH();                                                      \
  }

  ABSENCE_STEP_INSN(ABSENCE_STEP, from < len, ink_char_end(s, ascii, str, len, from), next < nearest)
  ABSENCE_STEP_INSN(
    ABSENCE_STEP_BACK,
    from > 0 && from <= len,
    nk_scheme_char_head_inline(s, str, len, from - 1),
    next > nearest
  )
#undef ABSENCE_STEP_INSN

  INSN(ABSENCE_SHORTER) {
    size_t entered = FRAME(absences)[ABSENCE_REGS * ARG(ABSENCE_SHORTER, ABSENCE) + ABSENCE_ENTERED];
    if (pos <= entered) {
      // Not in the programs of the compiler.
      goto fail;
    }
    size_t end = nk_scheme_char_head_inline(s, str, len, pos - 1);
    if (end < entered) {
      end = entered;
    }
    if (end != entered) {
      PUSH_CHOICE((uint32_t)(pc - insns), end);
    }
    pos = end;
    NEXT();
  }

  INSN(ABSENCE_SHORTER_BACK) {
    size_t entered = FRAME(absences)[ABSENCE_REGS * ARG(ABSENCE_SHORTER_BACK, ABSENCE) + ABSENCE_ENTERED];
    if (pos >= entered || pos >= len) {
      // Not in the programs of the compiler.
      goto fail;
    }
    size_t end = ink_char_end(s, ascii, str, len, pos);
    if (end > entered) {
      end = entered;
    }
    if (end != entered) {
      PUSH_CHOICE((uint32_t)(pc - insns), end);
    }
    pos = end;
    NEXT();
  }

  // A call enters a frame one deeper: initialized the first time it is
  // entered, and grown with the stacks.
  INSN(CALL) {
    STEP();
    size_t callee = frame + layout->frame_size;
    if (depth + 1 == frames_ready) {
      while (st->regs_cap - callee < layout->frame_size) {
        if ((err = grow(st, (void**)&st->regs, &st->regs_cap, sizeof(size_t))) != NK_SUCCESS) {
          goto error;
        }
      }
      regs = st->regs;
      init_frame(prog, layout, regs + callee);
      frames_ready++;
    }
    PUSH_TRAIL(TRAIL_CALL, 0, st->regs[callee + layout->ret], frame, 0);
    frame = callee;
    depth++;
    LOAD_REGS();
    regs[frame + layout->ret] = (size_t)(pc - insns) + 1;
    pc = insns + ARG(CALL, TARGET);
    DISPATCH();
  }

  INSN(RETURN) {
    STEP();
    if (depth == 0) {
      // Not in the programs of the compiler.
      goto fail;
    }
    PUSH_TRAIL(TRAIL_RETURN, 0, frame, 0, 0);
    pc = insns + regs[frame + layout->ret];
    frame -= layout->frame_size;
    depth--;
    LOAD_FRAME();
    DISPATCH();
  }

  INSN(JUMP_IF_SET) {
    if (caps[2 * ARG(JUMP_IF_SET, GROUP)] == INK_UNSET) {
      NEXT();
    }
    STEP();
    pc = insns + ARG(JUMP_IF_SET, TARGET);
    DISPATCH();
  }

  // The repetitions that check their iterations for emptiness record where
  // each iteration began; the others do not.
  INSN(REPEAT_INIT) {
    uint32_t k = ARG(REPEAT_INIT, REPEAT);
    PUSH_TRAIL(TRAIL_COUNT, k, FRAME(counts)[k], 0, 0);
    FRAME(counts)[k] = 0;
    if (prog->repeats[k].checks_empty) {
      // No iteration before: the check of an empty iteration does not read
      // those of an earlier run of the repetition.
      PUSH_TRAIL(TRAIL_LOOP, k, FRAME(loop_pos)[k], FRAME(loop_trail)[k], 0);
      FRAME(loop_pos)[k] = INK_UNSET;
    }
    NEXT();
  }

  INSN(REPEAT_GREEDY) {
    uint32_t k = ARG(REPEAT_GREEDY, REPEAT);
    const ink_repeat_t* rep = &prog->repeats[k];
    if (FRAME(counts)[k] >= rep->min) {
      if (FRAME(counts)[k] >= rep->max) {
        STEP();
        pc = insns + ARG(REPEAT_GREEDY, EXIT);
        DISPATCH();
      }
      MEMO_VISIT();
      PUSH_CHOICE(ARG(REPEAT_GREEDY, EXIT), pos);
    }
    // LOOP_ENTER, without moving to it.
    if (rep->checks_empty) {
      PUSH_TRAIL(TRAIL_LOOP, k, FRAME(loop_pos)[k], FRAME(loop_trail)[k], 0);
      FRAME(loop_pos)[k] = pos;
      FRAME(loop_trail)[k] = ttop;
    }
    pc += 2;
    DISPATCH();
  }

  INSN(REPEAT_LAZY) {
    uint32_t k = ARG(REPEAT_LAZY, REPEAT);
    const ink_repeat_t* rep = &prog->repeats[k];
    if (FRAME(counts)[k] < rep->min) {
      NEXT();
    }
    if (FRAME(counts)[k] < rep->max) {
      MEMO_VISIT();
      PUSH_CHOICE((uint32_t)(pc - insns) + 1, pos);
    }
    STEP();
    pc = insns + ARG(REPEAT_LAZY, EXIT);
    DISPATCH();
  }

  INSN(LOOP_ENTER) {
    uint32_t k = ARG(LOOP_ENTER, REPEAT);
    if (!prog->repeats[k].checks_empty) {
      NEXT();
    }
    PUSH_TRAIL(TRAIL_LOOP, k, FRAME(loop_pos)[k], FRAME(loop_trail)[k], 0);
    FRAME(loop_pos)[k] = pos;
    FRAME(loop_trail)[k] = ttop;
    NEXT();
  }

  INSN(REPEAT_END) {
    STEP();
    uint32_t k = ARG(REPEAT_END, REPEAT);
    const ink_repeat_t* rep = &prog->repeats[k];
    if (rep->checks_empty && FRAME(counts)[k] >= rep->min && pos == FRAME(loop_pos)[k]) {
      // An optional iteration that ends where it began: it is taken and
      // ends the repetition if the captures (the groups but the group 0) are
      // those of when an iteration of the repetition began at the position,
      // one after another up to this one.
      //
      // The trail is read back from its top. `virt` holds the value of each
      // group before the changes read (for the groups marked with `mark`),
      // and `diffs` the number of the groups whose value then is not the
      // value now. Each iteration began after its TRAIL_LOOP entry, which
      // holds where the one before it began.
      if (++mark == 0) {
        for (size_t i = 0; i <= prog->num_captures; i++) {
          REGS(marks)[i] = 0;
        }
        mark = 1;
      }
      size_t diffs = 0;
      size_t i = ttop;
      size_t began = FRAME(loop_trail)[k] < ttop ? FRAME(loop_trail)[k] : ttop;
      for (;;) {
        while (i > began) {
          // Each entry read is a step, so that a limit bounds the time.
          STEP();
          const trail_t* e = &trail[--i];
          if ((e->kind != TRAIL_CAPTURE && e->kind != TRAIL_CAPTURE_ENTER) || e->index == 0) {
            continue;
          }
          size_t n = e->index;
          size_t* now = &caps[2 * n];
          bool was = REGS(marks)[n] == mark && (REGS(virt)[2 * n] != now[0] || REGS(virt)[2 * n + 1] != now[1]);
          bool is = e->a != now[0] || e->b != now[1];
          REGS(marks)[n] = mark;
          REGS(virt)[2 * n] = e->a;
          REGS(virt)[2 * n + 1] = e->b;
          diffs = diffs - was + is;
        }
        if (diffs == 0) {
          pc = insns + ARG(REPEAT_END, EXIT);
          DISPATCH();
        }
        const trail_t* e = began > 0 ? &trail[began - 1] : NULL;
        if (e == NULL || e->kind != TRAIL_LOOP || e->index != k || e->a != pos) {
          break;
        }
        began = e->b < i ? e->b : i;
      }
    }
    if (rep->min != 0 || rep->max != INK_REPEAT_INFINITE) {
      PUSH_TRAIL(TRAIL_COUNT, k, FRAME(counts)[k], 0, 0);
      FRAME(counts)[k]++;
    }
    pc = insns + ARG(REPEAT_END, HEAD);
    DISPATCH();
  }

  // An atomic group and a lookaround hold the heights of the stack of the
  // choices and of the stack of the memo table where they began (and a
  // lookaround, the position).
  INSN(ATOMIC_BEGIN) {
    uint32_t k = ARG(ATOMIC_BEGIN, ATOMIC);
    FRAME(atomics)[2 * k] = ctop;
    FRAME(atomics)[2 * k + 1] = st->memo_top;
    NEXT();
  }

  INSN(ATOMIC_END) {
    uint32_t k = ARG(ATOMIC_END, ATOMIC);
    size_t height = FRAME(atomics)[2 * k];
    if (UNLIKELY(memo_on)) {
      memo_commit(st, FRAME(atomics)[2 * k + 1], k, height);
    }
    if (height < ctop) {
      ctop = height;
    }
    NEXT();
  }

  INSN(LOOK_BEGIN) {
    uint32_t k = ARG(LOOK_BEGIN, LOOK);
    FRAME(looks)[3 * k] = ctop;
    FRAME(looks)[3 * k + 1] = pos;
    FRAME(looks)[3 * k + 2] = st->memo_top;
    NEXT();
  }

  INSN(LOOK_END) {
    uint32_t k = ARG(LOOK_END, LOOK);
    MEMO_SETTLE(FRAME(looks)[3 * k + 2], true);
    if (FRAME(looks)[3 * k] < ctop) {
      ctop = FRAME(looks)[3 * k];
    }
    pos = FRAME(looks)[3 * k + 1];
    NEXT();
  }

  INSN(NEG_LOOK_BEGIN) {
    uint32_t k = ARG(NEG_LOOK_BEGIN, LOOK);
    FRAME(looks)[3 * k] = ctop;
    FRAME(looks)[3 * k + 2] = st->memo_top;
    PUSH_CHOICE(ARG(NEG_LOOK_BEGIN, AFTER), pos);
    NEXT();
  }

  INSN(NEG_LOOK_END) {
    uint32_t k = ARG(NEG_LOOK_END, LOOK);
    MEMO_SETTLE(FRAME(looks)[3 * k + 2], true);
    size_t height = FRAME(looks)[3 * k];
    if (height < ctop) {
      ctop = height;
    }
    goto fail;
  }

  INSN(SEARCH_NEXT) {
    uint8_t next = prog->search_next;
    if (pos >= len) {
      goto search_end;
    }
    if (next == INK_SEARCH_NEXT_SKIP) {
      if ((prog->prefilter.flags & INK_PREFILTER_ONCE) != 0) {
        goto search_end;
      }
      pos = next_line(prog, s, ascii, str, len, pos);
      if (pos == SIZE_MAX) {
        goto search_end;
      }
      next = INK_SEARCH_NEXT_PREFILTER;
    } else {
      size_t clen;
      ink_read_char(s, ascii, str, len, pos, &clen);
      pos += clen;
    }
    // The next position, unless the table of the prefilter lets it through
    // (it is a boundary), and the needle found last is still after it. A
    // position after the last one that a match fits (`cursor->last`) fails,
    // and the prefilter stops at it.
    if (
      next == INK_SEARCH_NEXT_PREFILTER || prog->prefilter_table[pos < len ? str[pos] : INK_PEEK_SIZE - 1] == 0 ||
      pos > cursor->needle_limit
    ) {
      pos = next == INK_SEARCH_NEXT_PREFILTER
              ? prefilter_next(prog, s, ascii, str, len, pos, begin_of_matching, cursor)
              : prefilter_next_table(prog, s, ascii, str, len, pos, cursor);
      if (pos == SIZE_MAX) {
        goto search_end;
      }
    }
    start = pos;
    if (memo_on && !prog->memo_backward) {
      memo_release_below(st, start);
    }
    PUSH_BOTTOM(bottom, start);
    pc = insns;
    DISPATCH();
  }

  INSN(NO_MATCH) {
    *result = RUN_NO_MATCH;
    SAVE_COUNTDOWN();
    return NK_SUCCESS;
  }

  VM_END

  // The end of a search, after the last position that it may try.
search_end:
  *result = RUN_NO_MATCH;
  SAVE_COUNTDOWN();
  return NK_SUCCESS;

  // The visit of an instruction that may be a memo point (`MEMO_VISIT`):
  // the matching uses the memo table from the first one after the countdown
  // of `INK_MEMO_AUTO`. If the matching reached the key before, it does as it
  // did from there (fails, fails below an atomic group, or goes to the end of
  // the lookaround, setting the groups it set). Otherwise the instruction
  // runs again, without a visit (`memo_countdown` is 1, then 0 after it).
memo_visit:
  if (!memo_on) {
    bool on;
    if ((err = memo_start(st, prog, len, &on)) != NK_SUCCESS) {
      goto error;
    }
    memo_on = on;
    if (!on) {
      memo_countdown = SIZE_MAX;
      DISPATCH();
    }
  }
  {
    uint32_t m = prog->memo_of_pc[pc - insns];
    memo_countdown = 1;
    if (m == INK_NO_MEMO) {
      DISPATCH();
    }
    uint64_t* w = memo_plain_words(st, prog, m, pos);
    if (w != NULL) {
      // A key of a bit, in a chunk made: failed if it is recorded.
      size_t k = prog->memo_plain_keys[m];
      uint64_t b = UINT64_C(1) << (pos & 63);
      if ((w[k] & b) != 0) {
        memo_countdown = 0;
        goto fail;
      }
      w[k] |= b;
      DISPATCH();
    }
    uint32_t v;
    switch (memo_visit(st, prog, m, FRAME(counts), FRAME(loop_pos), caps, FRAME(starts), pos, ctop, ttop, &v, &err)) {
      case MEMO_HIT:
      {
        memo_countdown = 0;
        const ink_memo_point_t* point = &prog->memo_points[m];
        uint32_t count;
        uint32_t atomic = memo_atomics(prog, m, v, &count);
        if (atomic != INK_NO_MEMO) {
          // The keys waiting in the atomic group go to its end too.
          memo_commit(st, FRAME(atomics)[2 * atomic + 1], atomic, FRAME(atomics)[2 * atomic]);
          if (FRAME(atomics)[2 * atomic] < ctop) {
            ctop = FRAME(atomics)[2 * atomic];
          }
        } else if (v == count + 2 && point->look_end != INK_NO_MEMO) {
          if (point->look_captures) {
            for (size_t i = 0; i < st->memo_replay_count; i++) {
              // A group not entered after the key begins (or ends, backward)
              // where it was entered; the trail tells it to the keys around.
              const size_t* g = st->memo_values + st->memo_replay + 3 * i;
              uint32_t n = (uint32_t)(g[0] >> 2);
              if ((g[0] & 1) != 0) {
                size_t backward = (g[0] >> 1) & 1;
                PUSH_TRAIL(TRAIL_CAPTURE, n, caps[2 * n], caps[2 * n + 1], backward);
                caps[2 * n] = backward ? g[1] : FRAME(starts)[n];
                caps[2 * n + 1] = backward ? FRAME(starts)[n] : g[2];
              } else {
                PUSH_TRAIL(TRAIL_CAPTURE_ENTER, n, caps[2 * n], caps[2 * n + 1], FRAME(starts)[n]);
                caps[2 * n] = g[1];
                caps[2 * n + 1] = g[2];
              }
            }
          }
          pc = insns + point->look_end;
          DISPATCH();
        }
        goto fail;
      }
      case MEMO_OFF:
        if (err != NK_SUCCESS) {
          goto error;
        }
        memo_on = false;
        memo_countdown = SIZE_MAX;
        st->memo_top = 0;
        DISPATCH();
      default:
        DISPATCH();
    }
  }

fail:
  // The bottom choice is never taken away: the heights of the atomic groups
  // and of the lookarounds are above it. A backtrack is not a step: the push
  // of the choice was.
  {
    const choice_t* c = &choices[--ctop];
    if (UNLIKELY(memo_on) && st->memo_top > 0 && st->memo_stack[st->memo_top - 1].height > ctop) {
      // The keys reached after the choice: their matching failed.
      if (memo_settle_failed(st, prog, ctop, &err) == MEMO_OFF) {
        if (err != NK_SUCCESS) {
          goto error;
        }
        memo_on = false;
        memo_countdown = SIZE_MAX;
        st->memo_top = 0;
      }
    }
    while (ttop > c->trail) {
      const trail_t* e = &trail[--ttop];
      switch ((trail_kind_t)e->kind) {
        case TRAIL_CAPTURE_ENTER:
          FRAME(starts)[e->index] = e->c;
          caps[2 * e->index] = e->a;
          caps[2 * e->index + 1] = e->b;
          break;
        case TRAIL_CAPTURE:
          caps[2 * e->index] = e->a;
          caps[2 * e->index + 1] = e->b;
          break;
        case TRAIL_LOOP:
          FRAME(loop_pos)[e->index] = e->a;
          FRAME(loop_trail)[e->index] = e->b;
          break;
        case TRAIL_COUNT:
          FRAME(counts)[e->index] = e->a;
          break;
        case TRAIL_LEVEL:
          FRAME(levels)[2 * e->index] = e->a;
          FRAME(levels)[2 * e->index + 1] = e->b;
          break;
        case TRAIL_CALL:
          regs[frame + layout->ret] = e->a;
          frame = e->b;
          depth--;
          LOAD_FRAME();
          break;
        case TRAIL_RETURN:
          frame = e->a;
          depth++;
          LOAD_FRAME();
          break;
        case TRAIL_ABSENCE:
          FRAME(absences)[ABSENCE_REGS * e->index + ABSENCE_ENTERED] = e->a;
          break;
      }
    }
    pos = c->pos;
    pc = insns + c->pc;
  }
  DISPATCH();

step_limit:
  err = NK_ERR_MATCH_STEP_LIMIT_EXCEEDED;
error:
  SAVE_COUNTDOWN();
  return err;

#undef UNLIKELY
#undef REGS
#undef FRAME
#undef LOAD_REGS
#undef LOAD_FRAME
#undef PUSH_CHOICE
#undef PUSH_BOTTOM
#undef PUSH_TRAIL
#undef INSN
#undef DISPATCH
#undef VM_BEGIN
#undef VM_END
#undef NEXT
#undef STEP
#undef MEMO_VISIT
#undef MEMO_SETTLE
}

// ============================================================================
//
// Searching
//
// ============================================================================

static nk_error_t prepare(const ink_program_t* prog, ink_matching_state_t* state, reg_layout_t* layout) {
  if (!reg_layout(prog, layout)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  if (state->regs_cap < layout->total) {
    size_t* regs = NARAKU_XREALLOC_SIZED(state->regs, layout->total * sizeof(size_t), state->regs_cap * sizeof(size_t));
    if (regs == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    state->regs = regs;
    state->regs_cap = layout->total;
  }
  return NK_SUCCESS;
}

static void fill_match(const ink_program_t* prog, const ink_matching_state_t* state, size_t at, ink_match_t* match) {
  memcpy(match->captures, state->regs, 2 * (prog->num_captures + 1) * sizeof(size_t));
  match->tried_at = at;
}

// Whether the matchings by the state run by the Pike VM.
static bool by_pike(const ink_program_t* prog, const ink_matching_state_t* state) {
  return state->engine == INK_ENGINE_PIKE && prog->nfa.num_states > 0;
}

// Whether the matchings by the state run by the DFA.
static bool by_dfa(const ink_program_t* prog, const ink_matching_state_t* state) {
  return state->engine == INK_ENGINE_DFA && prog->alphabet.num_classes > 0;
}

static nk_error_t vm_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
);

// Searches by the DFA (from `start` only, if `anchored`): the range of the
// match, then its groups by the virtual machine from its beginning if the
// program records them. `*done` is false if the search gave up.
static nk_error_t dfa_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool anchored,
  ink_match_t* match,
  bool* matched,
  bool* done
) {
  size_t begin;
  size_t end;
  ink_dfa_result_t result;
  nk_error_t err = ink_dfa_search(
    prog,
    &state->dfas[0],
    &state->dfas[1],
    state->step_limit,
    state->dfa_limit,
    str,
    len,
    start,
    begin_of_matching,
    anchored,
    &begin,
    &end,
    &result
  );
  *done = err != NK_SUCCESS || result != INK_DFA_GAVE_UP;
  if (err != NK_SUCCESS || result != INK_DFA_MATCH) {
    return err;
  }
  if (prog->nfa_saves) {
    return vm_match_at(prog, state, str, len, begin, begin_of_matching, match, matched);
  }
  // The groups that the NFA does not record (as in `x{0}`) are not set.
  match->captures[0] = begin;
  match->captures[1] = end;
  for (size_t i = 2; i < 2 * (prog->num_captures + 1); i++) {
    match->captures[i] = INK_UNSET;
  }
  match->tried_at = begin;
  *matched = true;
  return NK_SUCCESS;
}

nk_error_t ink_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  *matched = false;
  if (pos > len) {
    return NK_SUCCESS;
  }
  if (by_pike(prog, state)) {
    return ink_pike_search(
      prog, &state->pike, state->step_limit, state->stack_limit, str, len, pos, begin_of_matching, true, match, matched
    );
  }
  if (by_dfa(prog, state)) {
    bool done;
    nk_error_t err = dfa_search(prog, state, str, len, pos, begin_of_matching, true, match, matched, &done);
    if (done) {
      return err;
    }
  }
  return vm_match_at(prog, state, str, len, pos, begin_of_matching, match, matched);
}

// Runs the program by the virtual machine from `pos` only.
static nk_error_t vm_match_at(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  reg_layout_t layout;
  nk_error_t err = prepare(prog, state, &layout);
  if (err != NK_SUCCESS) {
    return err;
  }
  memo_begin_search(state, prog, str, len, pos, begin_of_matching, false);
  run_result_t result;
  size_t at;
  err = run(prog, state, &layout, str, len, pos, begin_of_matching, NULL, &at, &result);
  if (err == NK_SUCCESS && result == RUN_MATCH) {
    fill_match(prog, state, at, match);
    *matched = true;
  }
  memo_end_search(state, err, *matched, match);
  return err;
}

// Searches `str` from `start` (see `ink_search`), keeping the records of the
// memo table if `again` (see `ink_search_again`).
static nk_error_t search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool again,
  ink_match_t* match,
  bool* matched
) {
  if (by_pike(prog, state)) {
    return ink_pike_search(
      prog, &state->pike, state->step_limit, state->stack_limit, str, len, start, begin_of_matching, false, match, matched
    );
  }
  if (by_dfa(prog, state)) {
    bool done;
    nk_error_t err = dfa_search(prog, state, str, len, start, begin_of_matching, false, match, matched, &done);
    if (done) {
      return err;
    }
  }
  reg_layout_t layout;
  nk_error_t err = prepare(prog, state, &layout);
  if (err != NK_SUCCESS) {
    return err;
  }
  memo_begin_search(state, prog, str, len, start, begin_of_matching, again);
  nk_scheme_t s = prog->enc->scheme;
  bool ascii = (nk_scheme_info(s)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0;
  prefilter_cursor_t cursor;
  size_t first = SIZE_MAX;
  if (prefilter_begin(prog, len, &cursor)) {
    first = prefilter_next(prog, s, ascii, str, len, start, begin_of_matching, &cursor);
  }
  run_result_t result = RUN_NO_MATCH;
  size_t at;
  if (first != SIZE_MAX) {
    err = run(prog, state, &layout, str, len, first, begin_of_matching, &cursor, &at, &result);
  }
  if (err == NK_SUCCESS && result == RUN_MATCH) {
    fill_match(prog, state, at, match);
    *matched = true;
  }
  memo_end_search(state, err, *matched, match);
  return err;
}

nk_error_t ink_search(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  *matched = false;
  if (start > len) {
    return NK_SUCCESS;
  }
  return search(prog, state, str, len, start, begin_of_matching, false, match, matched);
}

nk_error_t ink_search_again(
  const ink_program_t* prog,
  ink_matching_state_t* state,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  ink_match_t* match,
  bool* matched
) {
  *matched = false;
  if (start > len) {
    return NK_SUCCESS;
  }
  return search(prog, state, str, len, start, begin_of_matching, true, match, matched);
}
