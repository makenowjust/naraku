#ifndef NARAKU_INTERNAL_ENGINE_INTERRUPT_POINT_H
#define NARAKU_INTERNAL_ENGINE_INTERRUPT_POINT_H

// A matching that ends within the first interval reaches no interrupt point.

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
  size_t reached;
} ink_interrupt_point_t;

#define INK_INTERRUPT_POINT_TICKS ((size_t)1 << 14)

#define INK_INTERRUPT_POINT_DFA_BYTES ((size_t)1 << 18)

#define INK_INTERRUPT_POINT_PIKE_WORK ((size_t)1 << 16)

#define INK_INTERRUPT_POINT_SCAN_BYTES ((size_t)1 << 22)

static inline void ink_interrupt_point_begin(ink_interrupt_point_t* interrupt_point) {
  interrupt_point->deadline = 0;
  interrupt_point->has_deadline = false;
}

/** The first read of the clock sets the deadline. */
nk_error_t ink_interrupt_point(ink_interrupt_point_t* interrupt_point);

#endif
