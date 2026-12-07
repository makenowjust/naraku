#ifndef NARAKU_INTERNAL_ENGINE_CHECK_H
#define NARAKU_INTERNAL_ENGINE_CHECK_H

// The check points of the matchings, for the sources of the engine. At
// intervals of its work, counted by each engine, a matching calls the
// interrupt check of the host and reads its clock for the timeout
// (`ink_check`). The intervals are long enough that the checks take a
// negligible part of the time, and the counts start again with each matching,
// so that a matching that ends within the first interval never checks.

#include <naraku/error.h>
#include <naraku/limits.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/**
 * The check points of a matching: the clock and the interrupt check of the
 * host (none if NULL) with their data, the timeout of the matching (0 for
 * none), and its deadline, set at the first check point that reads the
 * clock (`has_deadline`).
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
 * The bytes that the DFA reads between two check points (in either
 * direction), and the states of the NFA that the transitions that it makes
 * reach.
 */
#define INK_CHECK_DFA_BYTES ((size_t)1 << 18)

/**
 * The work of the Pike VM between two check points, which it checks before
 * each position it reads or tries from: a unit for each state of the NFA
 * that it reaches, for each slot of the groups that it copies, or sets for
 * a try, and for each state of a row of the table of the classes that it
 * makes.
 */
#define INK_CHECK_PIKE_WORK ((size_t)1 << 16)

/** The bytes that the scans of a prefilter read between two check points. */
#define INK_CHECK_SCAN_BYTES ((size_t)1 << 22)

/** Begins a matching with the timeout `timeout_ns` (0 for none): no deadline yet. */
static inline void ink_check_begin(ink_check_t* check, uint64_t timeout_ns) {
  check->timeout_ns = timeout_ns;
  check->deadline = 0;
  check->has_deadline = false;
}

/**
 * A check point of a matching (in src/engine/matching.c): calls the interrupt
 * check, and reads the clock if the matching has a timeout. Returns
 * `NK_ERR_MATCH_INTERRUPTED` if the interrupt check stops the matching, and
 * `NK_ERR_MATCH_TIMEOUT` if the clock is past the deadline. The first time
 * it reads the clock in a matching, it sets the deadline to the time plus the
 * timeout.
 */
nk_error_t ink_check(ink_check_t* check);

#endif
