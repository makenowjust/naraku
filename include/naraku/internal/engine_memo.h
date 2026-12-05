#ifndef NARAKU_INTERNAL_ENGINE_MEMO_H
#define NARAKU_INTERNAL_ENGINE_MEMO_H

// The memo table of the virtual machine (`ink_memo_table_t` of a matching
// state; see memo.c), for the virtual machine (vm.c).

#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_state.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/** The positions of a chunk of the memo table, as a shift (64 of them). */
#define INK_MEMO_CHUNK_SHIFT 6

/** What `ink_memo_visit` found, and what the other functions did. */
typedef enum {
  /** The key was not recorded: it is now, or waits. */
  INK_MEMO_NEW,
  /** The key was recorded (its value). */
  INK_MEMO_HIT,
  /** The point is not memoized for these registers. */
  INK_MEMO_SKIP,
  /** The table cannot hold a chunk: the matching does not use it any more. */
  INK_MEMO_OFF,
} ink_memo_result_t;

// The functions that each search and each try call are inline: a search is
// short in a scan of many matches.

/** Frees the memo table of `state`. */
void ink_memo_free(ink_matching_state_t* state);

/** Frees the chunks of the memo table, and clears its slots and its stack. */
void ink_memo_clear(ink_matching_state_t* state);

/** Frees the chunks of the memo table before the chunk of `pos` (see `ink_memo_release_below`). */
void ink_memo_free_chunks_below(ink_matching_state_t* state, size_t pos);

/**
 * Makes the memo table ready for a matching by `prog` of a string of `len`
 * bytes: sets `*on` if it can be used (its entries are within the limit),
 * and returns an error if it cannot but must be.
 */
nk_error_t ink_memo_start(ink_matching_state_t* state, const ink_program_t* prog, size_t len, bool* on);

/**
 * Frees the chunks of the memo table before the chunk of `pos`: a program
 * without memo points in lookbehinds does not read them again in the tries
 * from `pos` on.
 */
static inline void ink_memo_release_below(ink_matching_state_t* state, size_t pos) {
  if (state->memo.lo < state->memo.hi && state->memo.lo < pos >> INK_MEMO_CHUNK_SHIFT) {
    ink_memo_free_chunks_below(state, pos);
  }
}

/** Clears the records of the keys of the memo table at `pos`. */
static inline void ink_memo_clear_column(ink_matching_state_t* state, size_t pos) {
  size_t c = pos >> INK_MEMO_CHUNK_SHIFT;
  if (c < state->memo.lo || c >= state->memo.hi || state->memo.chunks[c] == NULL) {
    return;
  }
  uint64_t* words = state->memo.chunks[c];
  uint64_t mask = ~(UINT64_C(1) << (pos & 63));
  for (size_t k = 0; k < state->memo.chunk_words; k++) {
    words[k] &= mask;
  }
}

/**
 * Makes the memo table ready for a search by `prog` on `str` from `start`
 * where the matching began at `begin`: keeps the records of the last search
 * if `again` and it was on the same string by the same program (with the
 * same beginning, if the program reads it), and frees those it does not
 * read again; or clears it.
 */
static inline void ink_memo_begin_search(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin,
  bool again
) {
  if (
    again && state->memo.prog == prog && state->memo.str == str && state->memo.len == len &&
    (!prog->reads_begin || state->memo.begin == begin) &&
    (state->memo.open_pos == SIZE_MAX || start >= state->memo.open_pos)
  ) {
    state->memo.top = 0;
    if (start == state->memo.open_pos) {
      ink_memo_clear_column(state, start);
    }
    if (!prog->memo_backward) {
      ink_memo_release_below(state, start);
    }
  } else {
    ink_memo_clear(state);
    size_t keys = prog->memo_all_keys;
    state->memo.countdown = keys == 0 || len >= SIZE_MAX / keys ? SIZE_MAX : (len + 1) * keys;
  }
  state->memo.prog = prog;
  state->memo.str = str;
  state->memo.len = len;
  state->memo.begin = begin;
}

/**
 * Notes how the search ended for the next search again: a matching that
 * stopped at an error leaves keys that it did not know the matching from,
 * recorded as failed, anywhere before where it stopped; a match leaves them
 * at its end at most (out of the lookarounds and the atomic groups, the
 * keys are recorded when the matching reaches them, and the matching does
 * not read backward).
 */
static inline void
ink_memo_end_search(ink_matching_state_t* state, nk_error_t err, bool matched, const ink_match_t* match) {
  if (err != NK_SUCCESS) {
    state->memo.prog = NULL;
  } else {
    state->memo.open_pos = matched ? match->captures[1] : SIZE_MAX;
  }
}

/**
 * The words of the chunk of `pos`, if it is made and the point `m` has a
 * key without parts and a value of a bit (`memo_plain_keys`); otherwise
 * NULL, for `ink_memo_visit`.
 */
static inline uint64_t*
ink_memo_plain_words(const ink_matching_state_t* state, const ink_program_t* prog, uint32_t m, size_t pos) {
  size_t c = pos >> INK_MEMO_CHUNK_SHIFT;
  if (prog->memo_plain_keys[m] == SIZE_MAX || c < state->memo.lo || c >= state->memo.hi) {
    return NULL;
  }
  return state->memo.chunks[c];
}

/**
 * The number of the atomic groups around the point `m` (`*count`), and the
 * `level`-th of them (from 1, the outermost), or `INK_NO_MEMO`.
 */
uint32_t ink_memo_atomics(const ink_program_t* prog, uint32_t m, uint32_t level, uint32_t* count);

/**
 * Records the keys waiting above `height` on the stack of the memo table:
 * those whose matching went to the end of the lookaround (`ended`; the
 * trail up to `ttop` and the groups `caps` then), or failed.
 */
ink_memo_result_t ink_memo_settle(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  size_t height,
  bool ended,
  const ink_trail_t* trail,
  size_t ttop,
  const size_t* caps,
  nk_error_t* err
);

/**
 * Records the keys waiting on the stack of the memo table whose matching
 * failed: those whose heights are above `ctop`, the height of the stack of
 * the choices after a backtrack (the heights of the waiting keys do not go
 * down from the bottom of the stack).
 */
ink_memo_result_t
ink_memo_settle_failed(ink_matching_state_t* state, const ink_program_t* prog, size_t ctop, nk_error_t* err);

/**
 * The keys waiting above `height` on the stack of the memo table: their
 * matching went to the end of the atomic group `atomic`, which cuts the
 * stack of the choices to `cut`.
 */
void ink_memo_commit(ink_matching_state_t* state, size_t height, uint32_t atomic, size_t cut);

/**
 * Reaches the key of the memo point `m` at `pos` (by the registers of the
 * repetitions and the groups of the current frame), whose choice is pushed
 * at `height` of the stack of the choices, and the trail at `trail`: finds
 * its value (`*value`; and its groups, from `replay` in the values of the
 * memo table), or records it or makes it wait. Sets `*err` if it returns
 * `INK_MEMO_OFF` for an error.
 */
ink_memo_result_t ink_memo_visit(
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
);

/** What `ink_absence_resolve` found. */
typedef enum {
  /** X is to be read from a position (`*at`), then recorded (`ink_absence_record`). */
  INK_ABSENCE_READ,
  /** The nearest end of a match of X (`*end`; `INK_UNSET` for none). */
  INK_ABSENCE_END,
  /** The cache is not used (it sets the error, if any). */
  INK_ABSENCE_OFF,
} ink_absence_result_t;

/**
 * The absence operator `k` entered at `entered` in a string of `len` bytes,
 * by the earliest ends of the matches of X kept for the search (see
 * absence.c): where to read X from next, or the nearest end of a match of X
 * from `entered` or after it.
 */
ink_absence_result_t ink_absence_resolve(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  size_t len,
  size_t entered,
  size_t* at,
  size_t* end,
  nk_error_t* err
);

/**
 * Records the earliest end `end` of the matches of X of the absence
 * operator `k` from `at` (`INK_UNSET` for none), where `ink_absence_resolve`
 * said to read it, and the position after it, `next` (past the length of
 * the string after its end).
 */
nk_error_t ink_absence_record(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  size_t at,
  size_t end,
  size_t next
);

/**
 * The last position before `end` from `entered` that the matching steps
 * through, after `ink_absence_resolve` found `end` for `entered`.
 */
size_t ink_absence_last_before(const ink_matching_state_t* state, uint32_t k, size_t entered, size_t end);

/** Makes the caches of the absence operators for no string. */
void ink_absence_clear(ink_matching_state_t* state);

/** The bytes of the caches of the absence operators. */
size_t ink_absence_bytes(const ink_matching_state_t* state);

/** Frees the caches of the absence operators. */
void ink_absence_free(ink_matching_state_t* state);

#endif
