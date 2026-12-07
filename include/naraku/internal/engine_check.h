#ifndef NARAKU_INTERNAL_ENGINE_CHECK_H
#define NARAKU_INTERNAL_ENGINE_CHECK_H

// The check points of the matchings. At intervals of its work, counted by each
// engine, a matching calls the interrupt check of the host and reads its
// clock. The intervals are long enough that the checks take a negligible part
// of the time, and the counts start again with each matching, so that a
// matching that ends within the first interval never checks.

#include <naraku/error.h>
#include <naraku/limits.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/**
 * The clock and the interrupt check (none if NULL), the timeout (0 for none),
 * and the deadline, set at the first check point that reads the clock.
 */
typedef struct {
  nk_clock_t clock;
  void* clock_data;
  nk_interrupt_check_t interrupt_check;
  void* interrupt_data;
  uint64_t timeout_ns;
  uint64_t deadline;
  bool has_deadline;
} ink_check_t;

/**
 * The ticks of the virtual machine between two check points: a tick for each
 * backtrack, each move to a label (but those to the next instructions), each
 * character that a run of a loop of a character reads or gives back, and
 * each entry of the trail that the check of an empty iteration reads.
 */
#define INK_CHECK_TICKS ((size_t)1 << 14)

/**
 * The bytes that the DFA reads between two check points, and the states of
 * the NFA that its transitions reach.
 */
#define INK_CHECK_DFA_BYTES ((size_t)1 << 18)

/**
 * The work of the Pike VM between two check points, checked before each
 * position: a unit for each state of the NFA that it reaches, each slot that
 * it copies or sets, and each state of a row of the table of the classes
 * that it makes.
 */
#define INK_CHECK_PIKE_WORK ((size_t)1 << 16)

/** The bytes that the scans of a prefilter read between two check points. */
#define INK_CHECK_SCAN_BYTES ((size_t)1 << 22)

static inline void ink_check_begin(ink_check_t* check, uint64_t timeout_ns) {
  check->timeout_ns = timeout_ns;
  check->deadline = 0;
  check->has_deadline = false;
}

/**
 * Returns `NK_ERR_MATCH_INTERRUPTED` if the interrupt check stops the
 * matching, and `NK_ERR_MATCH_TIMEOUT` if the clock is past the deadline,
 * which the first read of the clock sets.
 */
nk_error_t ink_check(ink_check_t* check);

#endif
