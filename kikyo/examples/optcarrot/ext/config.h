#ifndef OPTCARROT_CONFIG_H
#define OPTCARROT_CONFIG_H

#include "ruby.h"
#include "optcarrot.h"

struct oc_video_t {
  VALUE object, fps, history;
  oc_i32_array_t palette;
};
struct oc_input_t {
  VALUE object, handle, buttons;
  uint64_t frame;
};
struct oc_audio_t {
  VALUE object;
  oc_config_t *config;
  size_t samples_per_frame;
};

// The generated NES handle marks this TypedData through its constructor argument.
struct oc_config_t {
  VALUE object, image;
  oc_context_t *context;
  oc_video_t video;
  oc_audio_t audio;
  oc_input_t input;
  bool sprite_limit, print_history, print_p95, verbose, started;
};

VALUE native_config_new(VALUE klass, VALUE object);
oc_config_t *native_config(VALUE value);
oc_nes_t *native_nes(VALUE handle);
VALUE dispose_drivers(VALUE data);
#endif
