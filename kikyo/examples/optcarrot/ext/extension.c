#include "ruby.h"
#include "optcarrot.h"
#include <time.h>

static VALUE get(VALUE self, const char* name) {
  return rb_ivar_get(self, rb_intern(name));
}

static oc_config_t *config_from_ruby(oc_context_t *, oc_arena_t *, VALUE);
#include "bindings.h"
#include "ruby_drivers.h"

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
  VALUE drivers, handle;
} ruby_drivers_t;

static VALUE input_buttons(VALUE self, VALUE handle) {
  VALUE pads = get(self, "@pads");
  if (NIL_P(pads)) {
    pads = rb_obj_alloc(rb_cObject);
    rb_ivar_set(pads, rb_intern("@nes"), handle);
    rb_define_singleton_method(pads, "keydown", keydown, 2);
    rb_define_singleton_method(pads, "keyup", keyup, 2);
    rb_ivar_set(self, rb_intern("@pads"), pads);
  }
  return pads;
}

static void input_tick(driver_port_t *port, uint64_t number) {
  ruby_drivers_t *run = (ruby_drivers_t *)port;
  if (!oc_frame_valid(nes_ptr(run->handle))) rb_raise(rb_eRuntimeError, "Unexpected native frame size");
  rb_thread_check_ints();
  VALUE input = get(run->drivers, "@input");
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input"))
    rb_funcall(input, rb_intern("tick"), 2, ULL2NUM(number), input_buttons(run->drivers, run->handle));
}

static double video_tick(driver_port_t *port, oc_i32_array_t *pixels) {
  ruby_drivers_t *run = (ruby_drivers_t *)port;
  VALUE video = get(run->drivers, "@video");
  VALUE fps = CLASS_OF(video) == rb_path2class("Optcarrot::Video")
                ? video_time(video)
                : rb_funcall(video, rb_intern("tick"), 1, output(pixels, rb_funcall(video, rb_intern("palette"), 0)));
  rb_ivar_set(run->drivers, rb_intern("@fps"), fps);
  return RB_FLOAT_TYPE_P(fps) ? RFLOAT_VALUE(fps) : FIXNUM_P(fps) ? (double)FIX2LONG(fps) : 0.0;
}

static void audio_tick(driver_port_t *port, oc_i32_array_t *audio_samples) {
  ruby_drivers_t *run = (ruby_drivers_t *)port;
  VALUE history = get(run->drivers, "@fps_history");
  if (!NIL_P(history)) {
    Check_Type(history, T_ARRAY);
    rb_ary_push(history, get(run->drivers, "@fps"));
  }
  VALUE audio = get(run->drivers, "@audio");
  if (CLASS_OF(audio) != rb_path2class("Optcarrot::Audio"))
    rb_funcall(audio, rb_intern("tick"), 1, output(audio_samples, Qnil));
  if (RTEST(get(run->drivers, "@verbose")))
    rb_funcall(get(run->drivers, "@conf"), rb_intern("info"), 1, rb_sprintf("frame %llu", (unsigned long long)nes_ptr(run->handle)->frame + 1));
}

static void dispose_drivers(driver_port_t *port, oc_nes_t *nes) {
  ruby_drivers_t *run = (ruby_drivers_t *)port;
  VALUE conf = get(run->drivers, "@conf"), video = get(run->drivers, "@video");
  VALUE checksum = Qnil;
  if (RTEST(get(conf, "@print_video_checksum")) && rb_obj_class(video) == rb_path2class("Optcarrot::Video")) {
    oc_i32_array_t *pixels = &nes->ppu->output_pixels;
    unsigned sum = 0;
    for (size_t i = 0; i < pixels->len; ++i) sum += (uint8_t)pixels->items[i];
    checksum = UINT2NUM(sum & 0xffff);
  }
  VALUE drivers = run->drivers;
  run->drivers = Qnil;
  rb_funcall(drivers, rb_intern("dispose"), 1, checksum);
}

static oc_config_t *config_from_ruby(oc_context_t *ctx, oc_arena_t *arena, VALUE conf) {
  VALUE image = rb_funcall(rb_path2class("Optcarrot::NES"), rb_intern("load_image"), 1, conf);
  uint32_t frames = NUM2UINT(get(conf, "@frames"));
  bool history = RTEST(get(conf, "@print_fps_history"));
  bool p95 = RTEST(get(conf, "@print_p95fps"));
  Check_Type(image, T_STRING);
  if (!oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eNotImpError, "Unsupported NES ROM");

  // The generated initializer consumes the image before control returns to Ruby.
  // Keep Ruby API calls above this point so GC cannot move the borrowed bytes.
  oc_config_t *config = oc_configure(ctx, arena, (const uint8_t*)RSTRING_PTR(image));
  config->frames = frames;
  config->print_fps_history = history;
  config->print_p95fps = p95;
  return config;
}

static VALUE nes_new(VALUE self, VALUE conf) {
  VALUE handle = c_nes_new(self, conf);
  VALUE drivers = rb_class_new_instance(1, &conf, rb_path2class("Optcarrot::NES::Drivers"));
  rb_ivar_set(handle, rb_intern("@drivers"), drivers);
  return handle;
}

static VALUE run_with_drivers(VALUE data) {
  ruby_drivers_t *run = (ruby_drivers_t *)data;
  return c_nes_run(Qnil, run->handle);
}

static VALUE disconnect_drivers(VALUE data) {
  ruby_drivers_t *run = (ruby_drivers_t *)data;
  oc_nes_t *nes = nes_ptr(run->handle);
  nes->input->port = nes->video->port = nes->audio->port = NULL;
  // Ruby exceptions can bypass the translated ensure.
  if (!NIL_P(run->drivers)) rb_funcall(run->drivers, rb_intern("dispose"), 1, Qnil);
  return Qnil;
}

static VALUE nes_run(VALUE self, VALUE handle) {
  oc_nes_t *nes = nes_ptr(handle);
  VALUE drivers = get(handle, "@drivers");
  if (NIL_P(drivers)) rb_raise(rb_eRuntimeError, "NES already started");
  rb_ivar_set(handle, rb_intern("@drivers"), Qnil);
  ruby_drivers_t run = {
    .base = {.input = input_tick, .video = video_tick, .audio = audio_tick, .dispose = dispose_drivers},
    .drivers = drivers, .handle = handle
  };
  nes->input->port = nes->video->port = nes->audio->port = &run.base;
  VALUE result = rb_ensure(run_with_drivers, (VALUE)&run, disconnect_drivers, (VALUE)&run);
  RB_GC_GUARD(drivers);
  RB_GC_GUARD(handle);
  return result;
}

void Init_optcarrot_native(void) {
  VALUE optcarrot = rb_define_module("Optcarrot");
  rb_define_const(optcarrot, "VERSION", rb_str_new_cstr(OC_VERSION));
  VALUE nes = rb_define_class_under(optcarrot, "NES", rb_cObject);
  rb_define_const(nes, "FPS", INT2NUM(OC_NES_FPS));
  ky_init();
  VALUE mod = rb_define_module_under(optcarrot, "Native");
  rb_define_module_function(mod, "nes_new", nes_new, 1);
  rb_define_module_function(mod, "nes_run", nes_run, 1);
}
