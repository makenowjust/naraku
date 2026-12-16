#include "ruby.h"
#include "optcarrot.h"
#include <time.h>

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
    rb_raise(rb_eArgError, "Invalid ROM image");
  if (!oc_load_configured(storage, (const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image), &options, init, reset))
    rb_raise(rb_eRuntimeError, "Could not initialize NES");
  if (old) storage->frame = old->frame;
}

static VALUE optional_frame(uint64_t limit) {
  return limit == UINT64_MAX ? Qnil : ULL2NUM(limit);
}

static oc_nes_t *nes_ptr(VALUE nes);

static VALUE history_array(VALUE nes, oc_float_array_t *history) {
  if (!oc_history_enabled(nes_ptr(nes))) return Qnil;
  VALUE array = get(nes, "@fps_history");
  if (NIL_P(array)) {
    array = rb_ary_new_capa(history->len);
    rb_ivar_set(nes, rb_intern("@fps_history"), array);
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

static VALUE output(oc_i32_array_t* buffer, VALUE palette) {
  VALUE result = rb_ary_new_capa(buffer->len);
  for (size_t i = 0; i < buffer->len; ++i) {
    int32_t n = buffer->items[i];
    rb_ary_push(result, NIL_P(palette) ? INT2NUM(n) : rb_ary_entry(palette, n));
  }
  return rb_obj_freeze(result);
}

static VALUE snapshot_pixels(VALUE self, oc_i32_array_t *buffer);
static VALUE snapshot_samples(VALUE self, oc_i32_array_t *buffer) {
  return output(buffer, Qnil);
}

static VALUE rom_view(VALUE self, oc_rom_ref_t ref) {
  VALUE view = get(self, "@rom");
  if (!NIL_P(view)) return view;
  const char *name = ref.tag == OC_ROM_REF_MMC3 ? "Optcarrot::Native::MMC3" :
                     ref.tag == OC_ROM_REF_MMC1 ? "Optcarrot::Native::MMC1" :
                     ref.tag == OC_ROM_REF_UX_ROM ? "Optcarrot::Native::UxROM" :
                     ref.tag == OC_ROM_REF_CNROM ? "Optcarrot::Native::CNROM" : "Optcarrot::Native::ROM";
  view = rb_obj_alloc(rb_path2class(name));
  rb_ivar_set(view, rb_intern("@owner"), self);
  return rb_obj_freeze(view);
}

static VALUE with_drivers(VALUE self, oc_nes_t *nes, oc_step_fn run);
#include "bindings.h"

static VALUE snapshot_pixels(VALUE self, oc_i32_array_t *buffer) {
  VALUE video = get(get(self, "@owner"), "@video");
  VALUE palette = rb_funcall(video, rb_intern("palette"), 0);
  Check_Type(palette, T_ARRAY);
  // The palette callback may have reset the nes.
  return output(&nes_ppu_ptr(self)->output_pixels, palette);
}

static VALUE save_fps_history(VALUE self) {
  return oc_history_enabled(nes_ptr(self)) ? Qtrue : Qfalse;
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
  size_t history_len;
  oc_step_fn run;
  oc_nes_t *nes;
} frame_t;

static void input_tick(driver_port_t *port, uint64_t number) {
  frame_t *frame = (frame_t *)port;
  if (!oc_frame_valid(frame->nes)) rb_raise(rb_eRuntimeError, "Unexpected native frame size");
  VALUE self = frame->owner, input = get(self, "@input");
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input"))
    rb_funcall(input, rb_intern("tick"), 2, ULL2NUM(number), get(self, "@pads"));
}

static double video_tick(driver_port_t *port, oc_i32_array_t *pixels) {
  frame_t *frame = (frame_t *)port;
  VALUE self = frame->owner, video = get(self, "@video");
  VALUE fps = CLASS_OF(video) == rb_path2class("Optcarrot::Video")
                ? video_time(video)
                : rb_funcall(video, rb_intern("tick"), 1, snapshot_pixels(get(self, "@ppu"), pixels));
  rb_ivar_set(self, rb_intern("@fps"), fps);
  return RB_FLOAT_TYPE_P(fps) ? RFLOAT_VALUE(fps) : FIXNUM_P(fps) ? (double)FIX2LONG(fps) : 0.0;
}

static void audio_tick(driver_port_t *port, oc_i32_array_t *audio_samples) {
  frame_t *frame = (frame_t *)port;
  if (frame->nes->fps_history.len > frame->history_len) {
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
  if (!oc_step(nes, frame->run)) {
    if (oc_context(nes)->error == 1) rb_memerror();
    rb_raise(rb_eRuntimeError, "Native NES step failed (check ROM bank selection)");
  }
  return Qnil;
}

static VALUE detach_frame(VALUE data) {
  oc_nes_t *nes = ((frame_t *)data)->nes;
  nes->input->port = nes->video->port = nes->audio->port = NULL;
  // A Ruby exception can unwind oc_context_run before it clears its jump target.
  oc_context(nes)->rescue = NULL;
  return Qnil;
}

static VALUE with_drivers(VALUE self, oc_nes_t *nes, oc_step_fn run) {
  if (nes->input->port) rb_raise(rb_eRuntimeError, "Cannot re-enter a frame");
  frame_t frame = {{input_tick, video_tick, audio_tick}, self, nes->fps_history.len, run, nes};
  rb_ensure(run_frame, (VALUE)&frame, detach_frame, (VALUE)&frame);
  VALUE next = ULL2NUM(nes->frame);
  rb_ivar_set(self, rb_intern("@frame"), next);
  if (RTEST(get(self, "@verbose")))
    rb_funcall(get(self, "@conf"), rb_intern("info"), 1, rb_sprintf("frame %" PRIsVALUE, next));
  return Qnil;
}

static VALUE prepare_rom(int argc, VALUE *argv, VALUE self) {
  rb_check_arity(argc, 0, 1);
  VALUE options = argc ? argv[0] : rb_const_get(rb_cObject, rb_intern("ARGV"));
  VALUE conf = rb_class_new_instance(1, &options, rb_path2class("Optcarrot::Config"));
  VALUE frames = get(conf, "@frames");
  if (!RB_INTEGER_TYPE_P(frames) || !RTEST(rb_funcall(frames, rb_intern("between?"), 2, INT2FIX(0), UINT2NUM(UINT32_MAX))) ||
      RTEST(get(conf, "@sprite_limit")) || RTEST(get(conf, "@load_cpu")) || RTEST(get(conf, "@load_ppu")) ||
      NUM2INT(get(conf, "@audio_sample_rate")) != 44100 || NUM2INT(get(conf, "@audio_bit_depth")) != 16)
    rb_raise(rb_eNotImpError, "Unsupported native NES configuration");
  VALUE path = get(conf, "@romfile");
  VALUE ext = rb_funcall(rb_cFile, rb_intern("extname"), 1, path);
  VALUE image = rb_str_cmp(ext, rb_str_new_cstr(".zip")) == 0
    ? rb_funcall(rb_path2class("Optcarrot::ROM"), rb_intern("zip_extract"), 1, path)
    : rb_funcall(rb_cFile, rb_intern("binread"), 1, path);
  if (!oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eNotImpError, "Unsupported NES cartridge");
  VALUE drivers = rb_funcall(rb_path2class("Optcarrot::Driver"), rb_intern("load"), 1, conf);
  rb_ivar_set(self, rb_intern("@conf"), conf);
  rb_ivar_set(self, rb_intern("@video"), rb_ary_entry(drivers, 0));
  rb_ivar_set(self, rb_intern("@audio"), rb_ary_entry(drivers, 1));
  rb_ivar_set(self, rb_intern("@input"), rb_ary_entry(drivers, 2));
  rb_ivar_set(self, rb_intern("@verbose"), NUM2INT(get(conf, "@loglevel")) >= 2 ? Qtrue : Qfalse);
  return rb_ary_new_from_args(2, rb_obj_freeze(image), conf);
}

static VALUE noop(VALUE self) { return Qnil; }

void Init_optcarrot_native(void) {
  VALUE mod = rb_define_module_under(rb_path2class("Optcarrot"), "Native");
  VALUE klass = rb_define_class_under(mod, "NES", rb_path2class("Optcarrot::NES"));
  register_nes(mod);
  rb_define_private_method(klass, "prepare_rom", prepare_rom, -1);
  rb_define_method(klass, "save_fps_history?", save_fps_history, 0);
  rb_define_method(nes_ppu_class, "dispose", noop, 0);
  VALUE rom = rb_define_class_under(mod, "ROM", rb_cObject);
  rb_define_class_under(mod, "MMC3", rom);
  rb_define_class_under(mod, "MMC1", rom);
  rb_define_class_under(mod, "UxROM", rom);
  rb_define_class_under(mod, "CNROM", rom);
  rb_define_method(rom, "save_battery", noop, 0);
}
