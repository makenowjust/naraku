#ifndef NARAKU_INTERNAL_ENGINE_CHECK_H
#define NARAKU_INTERNAL_ENGINE_CHECK_H

// A matching that ends within the first interval never checks.

#include <naraku/error.h>
#include <naraku/limits.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
  nk_clock_t clock;
  void* clock_data;
  nk_interrupt_check_t interrupt_check;
  void* interrupt_data;
  uint64_t timeout_ns;
  uint64_t deadline;
  bool has_deadline;
} ink_check_t;

#define INK_CHECK_TICKS ((size_t)1 << 14)

#define INK_CHECK_DFA_BYTES ((size_t)1 << 18)

#define INK_CHECK_PIKE_WORK ((size_t)1 << 16)

#define INK_CHECK_SCAN_BYTES ((size_t)1 << 22)

static inline void ink_check_begin(ink_check_t* check, uint64_t timeout_ns) {
  check->timeout_ns = timeout_ns;
  check->deadline = 0;
  check->has_deadline = false;
}

/** The first read of the clock sets the deadline. */
nk_error_t ink_check(ink_check_t* check);

#endif
