#include "ruby.h"
#include "core.h"
#include <time.h>

// The generated state holds no Ruby references. Keep the storage at a stable
// address even when the Ruby wrapper moves during GC compaction.
static size_t machine_size(const void* ptr) {
  return oc_state_size();
}

static const rb_data_type_t machine_type = {
  .wrap_struct_name = "Optcarrot::Native::Machine",
  .function = {.dfree = RUBY_TYPED_DEFAULT_FREE, .dsize = machine_size},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static VALUE supported(VALUE klass, VALUE image) {
  Check_Type(image, T_STRING);
  return oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)) ? Qtrue : Qfalse;
}

static VALUE machine_load(VALUE klass, VALUE image) {
  Check_Type(image, T_STRING);
  VALUE machine = TypedData_Wrap_Struct(klass, &machine_type, NULL);
  void* storage = ruby_xmalloc(oc_state_size());
  RTYPEDDATA_DATA(machine) = storage;
  if (!oc_load(storage, (const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eArgError, "Invalid NROM image");
  return machine;
}

static oc_nes_t* machine_ptr(VALUE machine) {
  oc_nes_t* nes;
  TypedData_Get_Struct(machine, oc_nes_t, &machine_type, nes);
  return nes;
}

static VALUE machine_reset(VALUE self, VALUE image) {
  Check_Type(image, T_STRING);
  if (!oc_load(machine_ptr(self), (const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eArgError, "Invalid NROM image");
  return Qnil;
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

static VALUE output(oc_buffer_t* buffer, VALUE palette) {
  VALUE result = rb_ary_new_capa(buffer->count);
  for (size_t i = 0; i < buffer->count; ++i) {
    int32_t n = buffer->items->items[i];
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

static VALUE get(VALUE self, const char* name) {
  return rb_ivar_get(self, rb_intern(name));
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

static VALUE step(VALUE self) {
  VALUE machine = get(self, "@machine");
  if (NIL_P(machine)) return rb_call_super(0, NULL);
  oc_nes_t* nes = machine_ptr(machine);
  VALUE pads = get(self, "@pads"), controllers = get(pads, "@pads");
  Check_Type(controllers, T_ARRAY);
  for (int i = 0; i < 2; ++i) {
    VALUE pad = rb_ary_entry(controllers, i);
    nes->cpu->pads->pads->items[i]->buttons = NUM2UINT(get(pad, "@buttons"));
  }
  oc_nes_step(nes);
  if (!oc_frame_valid(nes)) rb_raise(rb_eRuntimeError, "Unexpected native frame size");

  VALUE frame = get(self, "@frame"), input = get(self, "@input");
  VALUE video = get(self, "@video"), audio = get(self, "@audio");
  ID tick = rb_intern("tick");
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input")) rb_funcall(input, tick, 2, frame, pads);
  VALUE fps = CLASS_OF(video) == rb_path2class("Optcarrot::Video")
                ? video_time(video)
                : rb_funcall(video, tick, 1, pixels(machine, rb_funcall(video, rb_intern("palette"), 0)));
  rb_ivar_set(self, rb_intern("@fps"), fps);
  VALUE history = get(self, "@fps_history");
  if (RTEST(history)) {
    Check_Type(history, T_ARRAY);
    rb_ary_push(history, fps);
  }
  if (CLASS_OF(audio) != rb_path2class("Optcarrot::Audio")) rb_funcall(audio, tick, 1, samples(machine));
  VALUE next = ULL2NUM(NUM2ULL(frame) + 1);
  rb_ivar_set(self, rb_intern("@frame"), next);
  if (RTEST(get(self, "@verbose")))
    rb_funcall(get(self, "@conf"), rb_intern("info"), 1, rb_sprintf("frame %" PRIsVALUE, next));
  return Qnil;
}

void Init_optcarrot_native(void) {
  oc_init_tiles();
  VALUE mod = rb_define_module_under(rb_path2class("Optcarrot"), "Native");
  VALUE machine = rb_define_class_under(mod, "Machine", rb_cObject);
  rb_undef_alloc_func(machine);
  rb_define_singleton_method(machine, "supported?", supported, 1);
  rb_define_singleton_method(machine, "load", machine_load, 1);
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
