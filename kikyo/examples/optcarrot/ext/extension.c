#include "ruby.h"
#include "optcarrot.h"
#include <time.h>

static VALUE get(VALUE self, const char* name) {
  return rb_ivar_get(self, rb_intern(name));
}

static oc_config_t *config_from_ruby(oc_context_t *, oc_arena_t *, VALUE);
#include "bindings.h"

static oc_nes_t *nes_ptr(VALUE handle) {
  return &c_oc_nes_get(handle)->instance;
}

static uint32_t controller_index(VALUE controller) {
  int index = NUM2INT(controller);
  if (index < 0 || index >= 2) rb_raise(rb_eIndexError, "Invalid controller index");
  return (uint32_t)index;
}

static uint32_t button_index(VALUE button) {
  int bit = NUM2INT(button);
  if (bit < 0 || bit >= 8) rb_raise(rb_eRangeError, "Invalid NES button");
  return (uint32_t)bit;
}

static VALUE output(oc_i32_array_t* buffer, VALUE palette) {
  if (!NIL_P(palette)) Check_Type(palette, T_ARRAY);
  VALUE result = rb_ary_new_capa(buffer->len);
  for (size_t i = 0; i < buffer->len; ++i) {
    int32_t n = buffer->items[i];
    rb_ary_push(result, NIL_P(palette) ? INT2NUM(n) : rb_ary_entry(palette, n));
  }
  return rb_obj_freeze(result);
}

// Match Video#tick without materializing the output array on headless runs.
static VALUE video_time(VALUE video) {
  struct timespec now;
  if (clock_gettime(CLOCK_MONOTONIC, &now)) rb_sys_fail("clock_gettime");
  double timestamp = (double)now.tv_sec + (double)now.tv_nsec / 1e9;
  VALUE times = get(video, "@times");
  Check_Type(times, T_ARRAY);
  rb_ary_push(times, DBL2NUM(timestamp));
  if (RARRAY_LEN(times) > 10) rb_ary_shift(times);
  long n = RARRAY_LEN(times);
  return n < 2 ? INT2FIX(0) : DBL2NUM((n - 1) / (timestamp - NUM2DBL(rb_ary_entry(times, 0))));
}

// Only custom input drivers need a Ruby receiver for button events.
static VALUE keydown(VALUE self, VALUE index, VALUE button) {
  oc_nes_t *nes = nes_ptr(get(self, "@nes"));
  return UINT2NUM(oc_pads_keydown(nes->pads, controller_index(index), button_index(button)));
}

static VALUE keyup(VALUE self, VALUE index, VALUE button) {
  oc_nes_t *nes = nes_ptr(get(self, "@nes"));
  return UINT2NUM(oc_pads_keyup(nes->pads, controller_index(index), button_index(button)));
}

typedef struct {
  driver_port_t base;
  VALUE owner;
} ruby_drivers_t;

static VALUE input_buttons(VALUE self) {
  VALUE pads = get(self, "@pads");
  if (NIL_P(pads)) {
    pads = rb_obj_alloc(rb_cObject);
    rb_ivar_set(pads, rb_intern("@nes"), get(self, "@nes"));
    rb_define_singleton_method(pads, "keydown", keydown, 2);
    rb_define_singleton_method(pads, "keyup", keyup, 2);
    rb_ivar_set(self, rb_intern("@pads"), pads);
  }
  return pads;
}

static void input_tick(driver_port_t *port, uint64_t number) {
  VALUE owner = ((ruby_drivers_t *)port)->owner;
  if (!oc_frame_valid(nes_ptr(get(owner, "@nes")))) rb_raise(rb_eRuntimeError, "Unexpected native frame size");
  rb_thread_check_ints();
  VALUE input = get(owner, "@input");
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input"))
    rb_funcall(input, rb_intern("tick"), 2, ULL2NUM(number), input_buttons(owner));
}

static double video_tick(driver_port_t *port, oc_i32_array_t *pixels) {
  VALUE owner = ((ruby_drivers_t *)port)->owner;
  VALUE video = get(owner, "@video");
  VALUE fps = CLASS_OF(video) == rb_path2class("Optcarrot::Video")
                ? video_time(video)
                : rb_funcall(video, rb_intern("tick"), 1, output(pixels, rb_funcall(video, rb_intern("palette"), 0)));
  rb_ivar_set(owner, rb_intern("@fps"), fps);
  return RB_FLOAT_TYPE_P(fps) ? RFLOAT_VALUE(fps) : FIXNUM_P(fps) ? (double)FIX2LONG(fps) : 0.0;
}

static void audio_tick(driver_port_t *port, oc_i32_array_t *audio_samples) {
  VALUE owner = ((ruby_drivers_t *)port)->owner;
  VALUE history = get(owner, "@fps_history");
  if (!NIL_P(history)) {
    Check_Type(history, T_ARRAY);
    rb_ary_push(history, get(owner, "@fps"));
  }
  VALUE audio = get(owner, "@audio");
  if (CLASS_OF(audio) != rb_path2class("Optcarrot::Audio"))
    rb_funcall(audio, rb_intern("tick"), 1, output(audio_samples, Qnil));
  if (RTEST(get(owner, "@verbose")))
    rb_funcall(get(owner, "@conf"), rb_intern("info"), 1, rb_sprintf("frame %llu", (unsigned long long)nes_ptr(get(owner, "@nes"))->frame + 1));
}

static void dispose_drivers(driver_port_t *port, oc_nes_t *nes) {
  VALUE owner = ((ruby_drivers_t *)port)->owner;
  VALUE conf = get(owner, "@conf"), video = get(owner, "@video");
  VALUE checksum = Qnil;
  if (RTEST(get(conf, "@print_video_checksum")) && rb_obj_class(video) == rb_path2class("Optcarrot::Video")) {
    oc_i32_array_t *pixels = &nes->ppu->output_pixels;
    unsigned sum = 0;
    for (size_t i = 0; i < pixels->len; ++i) sum += (uint8_t)pixels->items[i];
    checksum = UINT2NUM(sum & 0xffff);
  }
  rb_funcall(owner, rb_intern("dispose"), 1, checksum);
}

// The generated handle marks the constructor argument for the entire run.
static oc_config_t *config_from_ruby(oc_context_t *ctx, oc_arena_t *arena, VALUE owner) {
  VALUE conf = get(owner, "@conf");
  uint32_t frames = NUM2UINT(get(conf, "@frames"));
  VALUE image = get(owner, "@image");
  Check_Type(image, T_STRING);
  if (!oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eNotImpError, "Unsupported NES ROM");

  ruby_drivers_t *drivers = oc_context_alloc(ctx, arena, sizeof(*drivers));
  drivers->base = (driver_port_t){.input = input_tick, .video = video_tick, .audio = audio_tick, .dispose = dispose_drivers};
  drivers->owner = owner;
  oc_config_t *config = oc_configure(ctx, arena, (const uint8_t*)RSTRING_PTR(image), &drivers->base);
  config->frames = frames;
  config->print_fps_history = RTEST(get(conf, "@print_fps_history"));
  config->print_p95fps = RTEST(get(conf, "@print_p95fps"));
  return config;
}

void Init_optcarrot_native(void) {
  register_nes(rb_define_module_under(rb_path2class("Optcarrot"), "Native"));
}
