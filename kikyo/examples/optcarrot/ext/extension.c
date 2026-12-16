#include "ruby.h"
#include "core.h"
#include <time.h>

// The generated state holds no Ruby references. Keep the storage at a stable
// address even when the Ruby wrapper moves during GC compaction.
static size_t machine_size(const void* ptr) {
  return oc_state_size();
}

static void machine_free(void* ptr) {
  oc_dispose(ptr);
  ruby_xfree(ptr);
}

static const rb_data_type_t machine_type = {
  .wrap_struct_name = "Optcarrot::Native::Machine",
  .function = {.dfree = machine_free, .dsize = machine_size},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE supported(VALUE klass, VALUE image) {
  Check_Type(image, T_STRING);
  return oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)) ? Qtrue : Qfalse;
}

static VALUE get(VALUE self, const char* name) {
  return rb_ivar_get(self, rb_intern(name));
}

static void* load_storage(VALUE image, const oc_config_t *options) {
  Check_Type(image, T_STRING);
  if (!oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eArgError, "Invalid NROM image");
  void* storage = ruby_xcalloc(1, oc_state_size());
  if (!oc_load_configured(storage, (const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image), options)) {
    machine_free(storage);
    rb_raise(rb_eRuntimeError, "Could not initialize NROM machine");
  }
  return storage;
}

static VALUE machine_load(int argc, VALUE *argv, VALUE klass) {
  VALUE image, conf;
  rb_scan_args(argc, argv, "11", &image, &conf);
  oc_config_t options = {0};
  if (!NIL_P(conf)) {
    options.frames = NUM2UINT(get(conf, "@frames"));
    options.print_fps_history = RTEST(get(conf, "@print_fps_history"));
    options.print_p95fps = RTEST(get(conf, "@print_p95fps"));
  }
  VALUE machine = TypedData_Wrap_Struct(klass, &machine_type, NULL);
  void* storage = load_storage(image, &options);
  RTYPEDDATA_DATA(machine) = storage;
  return machine;
}

static oc_nes_t* machine_ptr(VALUE machine) {
  oc_nes_t* nes;
  TypedData_Get_Struct(machine, oc_nes_t, &machine_type, nes);
  return nes;
}

static VALUE machine_reset(VALUE self, VALUE image) {
  Check_Type(image, T_STRING);
  oc_nes_t *old = machine_ptr(self);
  if (old->input->port) rb_raise(rb_eRuntimeError, "Cannot reset during a frame");
  oc_nes_t *storage = load_storage(image, old->conf);
  // NES#reset resets devices but keeps the run's frame number.
  storage->frame = old->frame;
  machine_free(old);
  RTYPEDDATA_DATA(self) = storage;
  return Qnil;
}

static VALUE frame_number(VALUE self) {
  return ULL2NUM(machine_ptr(self)->frame);
}

static VALUE frame_target(VALUE self) {
  uint64_t limit = machine_ptr(self)->frame_target;
  return limit == UINT64_MAX ? Qnil : ULL2NUM(limit);
}

static VALUE save_fps_history(VALUE self) {
  return machine_ptr(self)->fps_history ? Qtrue : Qfalse;
}

static VALUE key_event(VALUE self, VALUE controller, VALUE button, bool down) {
  int index = NUM2INT(controller), bit = NUM2INT(button);
  oc_pads_t *pads = machine_ptr(self)->pads;
  if (index < 0 || (size_t)index >= pads->pads.len) rb_raise(rb_eIndexError, "Invalid controller index");
  if (bit < 0 || bit >= 8) rb_raise(rb_eRangeError, "Invalid NES button");
  if (down) oc_pads_keydown(pads, index, bit);
  else oc_pads_keyup(pads, index, bit);
  return UINT2NUM(pads->pads.items[index]->buttons);
}

static VALUE keydown(VALUE self, VALUE controller, VALUE button) {
  return key_event(self, controller, button, true);
}

static VALUE keyup(VALUE self, VALUE controller, VALUE button) {
  return key_event(self, controller, button, false);
}

static VALUE ram(VALUE self) {
  oc_u32_array_t* memory = machine_ptr(self)->cpu->ram;
  VALUE result = rb_ary_new_capa(memory->len);
  for (size_t i = 0; i < memory->len; ++i) rb_ary_push(result, UINT2NUM(memory->items[i]));
  return rb_obj_freeze(result);
}

static VALUE current_clock(VALUE self) {
  return UINT2NUM(machine_ptr(self)->cpu->clk);
}
static VALUE next_frame_clock(VALUE self) {
  return UINT2NUM(machine_ptr(self)->cpu->clk_frame);
}
static VALUE total_clock(VALUE self) {
  return ULL2NUM(machine_ptr(self)->cpu->clk_total);
}
static VALUE pc(VALUE self) {
  return UINT2NUM(machine_ptr(self)->cpu->_pc);
}

static VALUE output(oc_i32_bounded_array_t* buffer, VALUE palette) {
  VALUE result = rb_ary_new_capa(buffer->len);
  for (size_t i = 0; i < buffer->len; ++i) {
    int32_t n = buffer->items[i];
    rb_ary_push(result, NIL_P(palette) ? INT2NUM(n) : rb_ary_entry(palette, n));
  }
  return rb_obj_freeze(result);
}

static VALUE pixels(VALUE self, VALUE palette) {
  Check_Type(palette, T_ARRAY);
  return output(machine_ptr(self)->ppu->output_pixels, palette);
}

static VALUE samples(VALUE self) {
  return output(machine_ptr(self)->apu->output, Qnil);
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

// The port and FPS handle live on the stack for one synchronous step.
// Their Ruby objects stay rooted even if a custom driver compacts the heap.
typedef struct {
  driver_fps_t base;
  VALUE owner;
} reading_t;

typedef struct {
  driver_port_t base;
  reading_t reading;
  VALUE machine;
  oc_nes_t *nes;
} frame_t;

static void input_tick(driver_port_t *port, uint64_t number) {
  frame_t *frame = (frame_t *)port;
  if (!oc_frame_valid(frame->nes)) rb_raise(rb_eRuntimeError, "Unexpected native frame size");
  VALUE self = frame->reading.owner, input = get(self, "@input");
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input"))
    rb_funcall(input, rb_intern("tick"), 2, ULL2NUM(number), get(self, "@pads"));
}

static driver_fps_t *video_tick(driver_port_t *port) {
  frame_t *frame = (frame_t *)port;
  VALUE self = frame->reading.owner, video = get(self, "@video");
  VALUE fps = CLASS_OF(video) == rb_path2class("Optcarrot::Video")
                ? video_time(video)
                : rb_funcall(video, rb_intern("tick"), 1, pixels(frame->machine, rb_funcall(video, rb_intern("palette"), 0)));
  rb_ivar_set(self, rb_intern("@fps"), fps);
  return &frame->reading.base;
}

static void record_fps(driver_fps_t *reading) {
  VALUE self = ((reading_t *)reading)->owner;
  VALUE history = get(self, "@fps_history");
  Check_Type(history, T_ARRAY);
  rb_ary_push(history, get(self, "@fps"));
}

static void audio_tick(driver_port_t *port) {
  frame_t *frame = (frame_t *)port;
  VALUE audio = get(frame->reading.owner, "@audio");
  if (CLASS_OF(audio) != rb_path2class("Optcarrot::Audio"))
    rb_funcall(audio, rb_intern("tick"), 1, samples(frame->machine));
}

static VALUE run_frame(VALUE data) {
  frame_t *frame = (frame_t *)data;
  oc_nes_t *nes = frame->nes;
  nes->input->port = nes->video->port = nes->audio->port = &frame->base;
  oc_nes_step(nes);
  return Qnil;
}

static VALUE detach_frame(VALUE data) {
  oc_nes_t *nes = ((frame_t *)data)->nes;
  nes->input->port = nes->video->port = nes->audio->port = NULL;
  nes->fps = NULL;
  return Qnil;
}

static VALUE step(VALUE self) {
  VALUE machine = get(self, "@machine");
  if (NIL_P(machine)) return rb_call_super(0, NULL);
  oc_nes_t* nes = machine_ptr(machine);
  if (nes->input->port) rb_raise(rb_eRuntimeError, "Cannot re-enter a frame");
  frame_t frame = {{input_tick, video_tick, audio_tick}, {{record_fps}, self}, machine, nes};
  rb_ensure(run_frame, (VALUE)&frame, detach_frame, (VALUE)&frame);
  VALUE next = ULL2NUM(nes->frame);
  rb_ivar_set(self, rb_intern("@frame"), next);
  if (RTEST(get(self, "@verbose")))
    rb_funcall(get(self, "@conf"), rb_intern("info"), 1, rb_sprintf("frame %" PRIsVALUE, next));
  return Qnil;
}

void Init_optcarrot_native(void) {
  VALUE mod = rb_define_module_under(rb_path2class("Optcarrot"), "Native");
  VALUE machine = rb_define_class_under(mod, "Machine", rb_cObject);
  rb_undef_alloc_func(machine);
  rb_define_singleton_method(machine, "supported?", supported, 1);
  rb_define_singleton_method(machine, "load", machine_load, -1);
  rb_define_method(machine, "frame", frame_number, 0);
  rb_define_method(machine, "frame_target", frame_target, 0);
  rb_define_method(machine, "save_fps_history?", save_fps_history, 0);
  rb_define_method(machine, "keydown", keydown, 2);
  rb_define_method(machine, "keyup", keyup, 2);
  rb_define_method(machine, "reset", machine_reset, 1);
  rb_define_method(machine, "ram", ram, 0);
  rb_define_method(machine, "current_clock", current_clock, 0);
  rb_define_method(machine, "next_frame_clock", next_frame_clock, 0);
  rb_define_method(machine, "total_clock", total_clock, 0);
  rb_define_method(machine, "pc", pc, 0);
  rb_define_method(machine, "pixels", pixels, 1);
  rb_define_method(machine, "samples", samples, 0);
  rb_define_method(mod, "step", step, 0);
}
