#ifndef NARAKU_INTERNAL_ENGINE_NFA_H
#define NARAKU_INTERNAL_ENGINE_NFA_H

// The matchings by the NFA of a program (`ink_nfa_t`), for the sources of the
// engine: the matching state keeps their buffers.

#include <naraku/error.h>
#include <naraku/internal/engine.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/** An entry of the stack of the Pike VM: a state to go to, or a slot to set back. */
typedef struct {
  /** The state, or `UINT32_MAX` to set the slot back. */
  uint32_t state;
  uint32_t slot;
  size_t value;
} ink_pike_frame_t;

/**
 * The buffers of the Pike VM, kept by a matching state for its matchings: of
 * each of the two lists of the threads (those at the position, and those
 * after its character), by the states of the NFA, the stamp of the list when
 * the matching reached the state, the states of the threads in the order of
 * their priority, and the slots of the thread at each state; the stack, and
 * the slots of the path and of the match. In one block of `bytes` bytes
 * (none with 0), for `cap_states` states and `cap_slots` slots.
 */
typedef struct {
  uint32_t* marks[2];
  uint32_t* order[2];
  size_t* slots[2];
  ink_pike_frame_t* stack;
  size_t* path;
  size_t* best;
  size_t cap_states;
  size_t cap_slots;
  size_t bytes;
  uint32_t stamp;
} ink_pike_buffers_t;

void ink_pike_buffers_free(ink_pike_buffers_t* buf);

/**
 * Searches the string by the NFA of `prog` as the Pike VM, from `start` (only
 * there if `anchored`), as `ink_search` does. Takes at most `step_limit`
 * steps (each state that a thread reaches is one), and buffers of
 * `stack_limit` bytes.
 */
nk_error_t ink_pike_search(
  const ink_program_t* prog,
  ink_pike_buffers_t* buf,
  size_t step_limit,
  size_t stack_limit,
  const uint8_t* str,
  size_t len,
  size_t start,
  size_t begin_of_matching,
  bool anchored,
  ink_match_t* match,
  bool* matched
);

#endif
