#ifndef NARAKU_INTERNAL_ENGINE_MEMO_H
#define NARAKU_INTERNAL_ENGINE_MEMO_H

#include <naraku/error.h>
#include <naraku/internal/engine.h>
#include <naraku/internal/engine_state.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define INK_MEMO_CHUNK_SHIFT 6

typedef enum {
  /** The key is recorded now, or waits. */
  INK_MEMO_NEW,
  INK_MEMO_HIT,
  INK_MEMO_SKIP,
  /** The table cannot hold a chunk, and the matching does not use it any more. */
  INK_MEMO_OFF,
} ink_memo_result_t;

// Inline: a search is short in a scan of many matches.

void ink_memo_free(nk_matching_state_t* state);

void ink_memo_clear(nk_matching_state_t* state);

void ink_memo_stop(nk_matching_state_t* state);

void ink_memo_free_chunks_below(nk_matching_state_t* state, size_t pos);

/** Returns an error if the memo table must be used but is over the limit. */
nk_error_t ink_memo_start(nk_matching_state_t* state, const ink_program_body_t* prog, size_t len, bool* on);

/** Only for a program without memo locations in lookbehinds, which does not read them again. */
static inline void ink_memo_release_below(nk_matching_state_t* state, size_t pos) {
  if (state->memo.lo < state->memo.hi && state->memo.lo < pos >> INK_MEMO_CHUNK_SHIFT) {
    ink_memo_free_chunks_below(state, pos);
  }
}

void ink_memo_free_chunks_from(nk_matching_state_t* state, size_t pos);

/** The caller's tries of a backward search, this one and those before it, read no position from `pos` on. */
static inline void ink_memo_release_from(nk_matching_state_t* state, size_t pos) {
  if (state->memo.lo < state->memo.hi && state->memo.hi > (pos + 63) >> INK_MEMO_CHUNK_SHIFT) {
    ink_memo_free_chunks_from(state, pos);
  }
}

static inline void ink_memo_clear_column(nk_matching_state_t* state, size_t pos) {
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

typedef enum {
  INK_MEMO_FRESH,
  INK_MEMO_AGAIN_AFTER,
  INK_MEMO_AGAIN_BEFORE,
} ink_memo_again_t;

static inline void ink_memo_begin_search(
  nk_matching_state_t* state,
  const ink_program_body_t* prog,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin,
  ink_memo_again_t again
) {
  if (
    again != INK_MEMO_FRESH && state->memo.prog == prog && state->memo.str == str && state->memo.len == len &&
    (!prog->reads_begin || state->memo.begin == begin) &&
    (state->memo.open_pos == SIZE_MAX || (again == INK_MEMO_AGAIN_AFTER && start >= state->memo.open_pos))
  ) {
    state->memo.top = 0;
    if (state->memo.lo < state->memo.hi) {
      if (start == state->memo.open_pos) {
        ink_memo_clear_column(state, start);
      }
      if (again == INK_MEMO_AGAIN_AFTER && !prog->memo_backward) {
        ink_memo_release_below(state, start);
      }
    }
  } else {
    ink_memo_clear(state);
    size_t keys = prog->memo_countdown_keys;
    state->memo.countdown = keys == 0 || len >= SIZE_MAX / keys ? SIZE_MAX : (len + 1) * keys;
    state->memo.visits = 0;
    state->memo.prog = prog;
    state->memo.str = str;
    state->memo.len = len;
    state->memo.begin = begin;
  }
}

/**
 * A matching that stopped at an error leaves keys wrongly recorded as failed
 * anywhere before where it stopped; a match leaves them at its end at most.
 */
static inline void
ink_memo_end_search(nk_matching_state_t* state, nk_error_t err, bool matched, const nk_match_t* match) {
  if (err != NK_SUCCESS) {
    state->memo.prog = NULL;
  } else {
    state->memo.open_pos = matched ? match->captures[1] : SIZE_MAX;
  }
}

static inline uint64_t*
ink_memo_plain_words(const nk_matching_state_t* state, const ink_program_body_t* prog, uint32_t m, size_t pos) {
  size_t c = pos >> INK_MEMO_CHUNK_SHIFT;
  if (prog->memo_plain_keys[m] == SIZE_MAX || c < state->memo.lo || c >= state->memo.hi) {
    return NULL;
  }
  return state->memo.chunks[c];
}

/** `level` counts from 1, the outermost. */
uint32_t ink_memo_atomics(const ink_program_body_t* prog, uint32_t m, uint32_t level, uint32_t* count);

ink_memo_result_t ink_memo_settle(
  nk_matching_state_t* state,
  const ink_program_body_t* prog,
  size_t height,
  bool ended,
  const ink_trail_t* trail,
  size_t ttop,
  const size_t* caps,
  nk_error_t* err
);

/** Relies on the heights of the waiting keys not going down from the bottom of the stack. */
ink_memo_result_t
ink_memo_settle_failed(nk_matching_state_t* state, const ink_program_body_t* prog, size_t ctop, nk_error_t* err);

void ink_memo_commit(nk_matching_state_t* state, size_t height, uint32_t atomic, size_t cut);

/** Sets `*err` if it returns `INK_MEMO_OFF` for an error. */
ink_memo_result_t ink_memo_visit(
  nk_matching_state_t* state,
  const ink_program_body_t* prog,
  uint32_t m,
  const size_t* counts,
  const size_t* loop_pos,
  const size_t* caps,
  const size_t* starts,
  const size_t* nearest,
  size_t nearest_stride,
  size_t pos,
  size_t height,
  size_t trail,
  uint32_t* value,
  nk_error_t* err
);

void ink_absences_free(nk_matching_state_t* state);

void ink_absences_begin_search(
  nk_matching_state_t* state,
  const ink_program_body_t* prog,
  const uint8_t* str,
  size_t len,
  size_t start,
  bool again
);

/** Returns false if the end is neither known nor found by the DFAs. */
bool ink_absence_nearest(
  nk_matching_state_t* state,
  const ink_program_body_t* prog,
  uint32_t k,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t* end,
  nk_error_t* err
);

nk_error_t
ink_absence_keep(nk_matching_state_t* state, const ink_program_body_t* prog, uint32_t k, size_t pos, size_t end);

#endif
