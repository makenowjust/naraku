#pragma once

#include <ruby.h>
#include "host.h"

void finish_ppu(host_value_t device);
void finish_cpu(host_value_t cpu);
void setup_frame(host_value_t cpu, host_value_t ppu);
VALUE ppu_run(VALUE self);
VALUE cpu_run(VALUE self);
VALUE apu_vsync(VALUE self);
VALUE deliver_frame(VALUE self);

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
