#pragma once

#include <ruby.h>
#include "host.h"

// Handles are borrowed for the duration of a call. Ruby owns the device graph.
_Static_assert(sizeof(VALUE) == sizeof(size_t), "host_value_t must hold a Ruby VALUE");
static inline host_value_t box(VALUE value) {
  return (host_value_t){value};
}
static inline VALUE unbox(host_value_t value) {
  return value.bits;
}
static inline VALUE boolean(bool value) {
  return value ? Qtrue : Qfalse;
}

// Replace the eight pixels selected by fine scrolling after an optional
// half-rotation of the 16-pixel background window.
static inline void copy_tile(VALUE window, uint32_t offset, VALUE tile, bool rotate) {
  if (rotate) {
    for (int i = 0; i < 8; i++) {
      VALUE low = rb_ary_entry(window, i);
      rb_ary_store(window, i, rb_ary_entry(window, i + 8));
      rb_ary_store(window, i + 8, low);
    }
  }
  for (int i = 0; i < 8; i++) rb_ary_store(window, offset + i, rb_ary_entry(tile, i));
}
