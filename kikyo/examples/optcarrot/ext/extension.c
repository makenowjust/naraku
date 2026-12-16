#include "ruby.h"
#include "core.h"
#include <time.h>

static VALUE supported(VALUE klass, VALUE image) {
  Check_Type(image, T_STRING);
  return oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)) ? Qtrue : Qfalse;
}

static VALUE get(VALUE self, const char* name) {
  return rb_ivar_get(self, rb_intern(name));
}

static void load_cartridge(oc_nes_t *storage, VALUE args, oc_nes_t *old, oc_init_fn init, oc_reset_fn reset) {
  if (old && old->input->port) rb_raise(rb_eRuntimeError, "Cannot reset during a frame");
  Check_Type(args, T_ARRAY);
  rb_check_arity(RARRAY_LENINT(args), 1, 2);
  VALUE image = rb_ary_entry(args, 0), conf = rb_ary_entry(args, 1);
  Check_Type(image, T_STRING);
  oc_config_t options = {0};
  if (old) options = *old->conf;
  else if (!NIL_P(conf)) {
    options.frames = NUM2UINT(get(conf, "@frames"));
    options.print_fps_history = RTEST(get(conf, "@print_fps_history"));
    options.print_p95fps = RTEST(get(conf, "@print_p95fps"));
  }
  if (!oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eArgError, "Invalid NROM image");
  if (!oc_load_configured(storage, (const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image), &options, init, reset))
    rb_raise(rb_eRuntimeError, "Could not initialize NROM machine");
  if (old) storage->frame = old->frame;
}

static VALUE optional_frame(uint64_t limit) {
  return limit == UINT64_MAX ? Qnil : ULL2NUM(limit);
}

static VALUE history_array(VALUE machine, oc_float_bounded_array_t *history) {
  if (!history) return Qnil;
  VALUE array = get(machine, "@fps_history");
  if (NIL_P(array)) {
    array = rb_ary_new();
    rb_ivar_set(machine, rb_intern("@fps_history"), array);
  }
  return array;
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

static VALUE snapshot_ram(VALUE self, oc_u32_array_t *memory) {
  VALUE result = rb_ary_new_capa(memory->len);
  for (size_t i = 0; i < memory->len; ++i) rb_ary_push(result, UINT2NUM(memory->items[i]));
  return rb_obj_freeze(result);
}

static VALUE output(oc_i32_bounded_array_t* buffer, VALUE palette) {
  VALUE result = rb_ary_new_capa(buffer->len);
  for (size_t i = 0; i < buffer->len; ++i) {
    int32_t n = buffer->items[i];
    rb_ary_push(result, NIL_P(palette) ? INT2NUM(n) : rb_ary_entry(palette, n));
  }
  return rb_obj_freeze(result);
}

static VALUE snapshot_pixels(VALUE self, oc_i32_bounded_array_t *buffer);
static VALUE snapshot_samples(VALUE self, oc_i32_bounded_array_t *buffer) {
  return output(buffer, Qnil);
}

static VALUE with_drivers(VALUE self, oc_nes_t *nes, void (*run)(oc_nes_t*));
#include "bindings.h"

static VALUE snapshot_pixels(VALUE self, oc_i32_bounded_array_t *buffer) {
  VALUE video = get(get(self, "@owner"), "@video");
  VALUE palette = rb_funcall(video, rb_intern("palette"), 0);
  Check_Type(palette, T_ARRAY);
  // The palette callback may have reset the machine.
  return output(machine_ppu_ptr(self)->output_pixels, palette);
}

static VALUE save_fps_history(VALUE self) {
  return machine_ptr(self)->fps_history ? Qtrue : Qfalse;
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

// One synchronous step appends at most one FPS sample.
typedef struct {
  driver_port_t base;
  VALUE owner;
  double sample;
  void (*run)(oc_nes_t*);
  oc_nes_t *nes;
} frame_t;

static void input_tick(driver_port_t *port, uint64_t number) {
  frame_t *frame = (frame_t *)port;
  if (!oc_frame_valid(frame->nes)) rb_raise(rb_eRuntimeError, "Unexpected native frame size");
  VALUE self = frame->owner, input = get(self, "@input");
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input"))
    rb_funcall(input, rb_intern("tick"), 2, ULL2NUM(number), get(self, "@pads"));
}

static double video_tick(driver_port_t *port, oc_i32_bounded_array_t *pixels) {
  frame_t *frame = (frame_t *)port;
  VALUE self = frame->owner, video = get(self, "@video");
  VALUE fps = CLASS_OF(video) == rb_path2class("Optcarrot::Video")
                ? video_time(video)
                : rb_funcall(video, rb_intern("tick"), 1, snapshot_pixels(get(self, "@ppu"), pixels));
  rb_ivar_set(self, rb_intern("@fps"), fps);
  return RB_FLOAT_TYPE_P(fps) ? RFLOAT_VALUE(fps) : FIXNUM_P(fps) ? (double)FIX2LONG(fps) : 0.0;
}

static void audio_tick(driver_port_t *port, oc_i32_bounded_array_t *audio_samples) {
  frame_t *frame = (frame_t *)port;
  oc_float_bounded_array_t *samples = frame->nes->fps_history;
  if (samples && samples->invalid) rb_raise(rb_eRuntimeError, "Unexpected FPS sample count");
  if (samples && samples->len) {
    VALUE history = get(frame->owner, "@fps_history");
    Check_Type(history, T_ARRAY);
    // Keep the exact Ruby return value, including the initial integer zero.
    rb_ary_push(history, get(frame->owner, "@fps"));
  }
  VALUE audio = get(frame->owner, "@audio");
  if (CLASS_OF(audio) != rb_path2class("Optcarrot::Audio"))
    rb_funcall(audio, rb_intern("tick"), 1, output(audio_samples, Qnil));
}

static VALUE run_frame(VALUE data) {
  frame_t *frame = (frame_t *)data;
  oc_nes_t *nes = frame->nes;
  nes->input->port = nes->video->port = nes->audio->port = &frame->base;
  if (nes->fps_history)
    *nes->fps_history = (oc_float_bounded_array_t){.items = &frame->sample, .cap = 1};
  frame->run(nes);
  return Qnil;
}

static VALUE detach_frame(VALUE data) {
  oc_nes_t *nes = ((frame_t *)data)->nes;
  nes->input->port = nes->video->port = nes->audio->port = NULL;
  if (nes->fps_history) *nes->fps_history = (oc_float_bounded_array_t){0};
  return Qnil;
}

static VALUE with_drivers(VALUE self, oc_nes_t *nes, void (*run)(oc_nes_t*)) {
  if (nes->input->port) rb_raise(rb_eRuntimeError, "Cannot re-enter a frame");
  VALUE machine = get(self, "@machine");
  frame_t frame = {{input_tick, video_tick, audio_tick}, self, 0.0, run, nes};
  rb_ensure(run_frame, (VALUE)&frame, detach_frame, (VALUE)&frame);
  VALUE next = ULL2NUM(nes->frame);
  RB_GC_GUARD(machine);
  rb_ivar_set(self, rb_intern("@frame"), next);
  if (RTEST(get(self, "@verbose")))
    rb_funcall(get(self, "@conf"), rb_intern("info"), 1, rb_sprintf("frame %" PRIsVALUE, next));
  return Qnil;
}

void Init_optcarrot_native(void) {
  VALUE mod = rb_define_module_under(rb_path2class("Optcarrot"), "Native");
  register_machine(mod);
  rb_define_singleton_method(machine_class, "supported?", supported, 1);
  rb_define_method(machine_class, "save_fps_history?", save_fps_history, 0);
}
