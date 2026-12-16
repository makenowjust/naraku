#include "ruby.h"
#include "optcarrot.h"
#include <time.h>

static VALUE get(VALUE self, const char* name) {
  return rb_ivar_get(self, rb_intern(name));
}

static void load_cartridge(oc_nes_t *storage, VALUE args, oc_init_fn init) {
  Check_Type(args, T_ARRAY);
  rb_check_arity(RARRAY_LENINT(args), 1, 2);
  VALUE image = rb_ary_entry(args, 0), conf = rb_ary_entry(args, 1);
  Check_Type(image, T_STRING);
  oc_config_t options = {0};
  if (!NIL_P(conf)) {
    options.frames = NUM2UINT(get(conf, "@frames"));
    options.print_fps_history = RTEST(get(conf, "@print_fps_history"));
    options.print_p95fps = RTEST(get(conf, "@print_p95fps"));
  }
  if (!oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eArgError, "Invalid ROM image");
  if (!oc_load_configured(storage, (const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image), &options, init, NULL))
    rb_raise(rb_eRuntimeError, "Could not initialize NES");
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

static VALUE with_drivers(VALUE self, oc_nes_t *nes, oc_nes_fn run);
#include "bindings.h"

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
  bool disposed;
  oc_nes_fn run;
  oc_nes_t *nes;
} run_t;

static VALUE input_buttons(VALUE self) {
  VALUE pads = get(self, "@pads");
  if (NIL_P(pads)) {
    pads = rb_obj_alloc(rb_cObject);
    rb_ivar_set(pads, rb_intern("@nes"), self);
    rb_define_singleton_method(pads, "keydown", keydown, 2);
    rb_define_singleton_method(pads, "keyup", keyup, 2);
    rb_ivar_set(self, rb_intern("@pads"), pads);
  }
  return pads;
}

static void input_tick(driver_port_t *port, uint64_t number) {
  run_t *run = (run_t *)port;
  if (!oc_frame_valid(run->nes)) rb_raise(rb_eRuntimeError, "Unexpected native frame size");
  rb_thread_check_ints();
  VALUE self = run->owner, input = get(self, "@input");
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input"))
    rb_funcall(input, rb_intern("tick"), 2, ULL2NUM(number), input_buttons(self));
}

static double video_tick(driver_port_t *port, oc_i32_array_t *pixels) {
  run_t *run = (run_t *)port;
  VALUE self = run->owner, video = get(self, "@video");
  VALUE fps = CLASS_OF(video) == rb_path2class("Optcarrot::Video")
                ? video_time(video)
                : rb_funcall(video, rb_intern("tick"), 1, output(pixels, rb_funcall(video, rb_intern("palette"), 0)));
  rb_ivar_set(self, rb_intern("@fps"), fps);
  return RB_FLOAT_TYPE_P(fps) ? RFLOAT_VALUE(fps) : FIXNUM_P(fps) ? (double)FIX2LONG(fps) : 0.0;
}

static void audio_tick(driver_port_t *port, oc_i32_array_t *audio_samples) {
  run_t *run = (run_t *)port;
  if (oc_history_enabled(run->nes)) {
    VALUE history = get(run->owner, "@fps_history");
    Check_Type(history, T_ARRAY);
    rb_ary_push(history, get(run->owner, "@fps"));
  }
  VALUE audio = get(run->owner, "@audio");
  if (CLASS_OF(audio) != rb_path2class("Optcarrot::Audio"))
    rb_funcall(audio, rb_intern("tick"), 1, output(audio_samples, Qnil));
  if (RTEST(get(run->owner, "@verbose")))
    rb_funcall(get(run->owner, "@conf"), rb_intern("info"), 1, rb_sprintf("frame %llu", (unsigned long long)run->nes->frame + 1));
}

static void print_line(VALUE line) {
  rb_funcall(rb_stdout, rb_intern("puts"), 1, line);
}

static void dispose_drivers(driver_port_t *port) {
  run_t *run = (run_t *)port;
  run->disposed = true;
  VALUE self = run->owner, conf = get(self, "@conf"), video = get(self, "@video");
  VALUE fps = get(self, "@fps"), history = get(self, "@fps_history");
  if (RTEST(fps)) {
    rb_funcall(conf, rb_intern("info"), 1, rb_sprintf("fps: %.2f (in the last 10 frames)", NUM2DBL(fps)));
    if (RTEST(get(conf, "@print_fps_history")) || RTEST(get(conf, "@print_p95fps"))) Check_Type(history, T_ARRAY);
    if (RTEST(get(conf, "@print_fps_history"))) {
      print_line(rb_str_new_cstr("frame,fps-history"));
      for (long i = 0; i < RARRAY_LEN(history); ++i)
        print_line(rb_sprintf("%ld,%" PRIsVALUE, i, rb_ary_entry(history, i)));
    }
    if (RTEST(get(conf, "@print_p95fps"))) {
      VALUE sorted = rb_ary_sort(history);
      print_line(rb_sprintf("p95 fps: %" PRIsVALUE, rb_ary_entry(sorted, RARRAY_LEN(sorted) / 20)));
    }
    if (RTEST(get(conf, "@print_fps"))) print_line(rb_sprintf("fps: %" PRIsVALUE, fps));
  }
  if (RTEST(get(conf, "@print_video_checksum")) && rb_obj_class(video) == rb_path2class("Optcarrot::Video")) {
    oc_i32_array_t *pixels = &run->nes->ppu->output_pixels;
    unsigned sum = 0;
    for (size_t i = 0; i < pixels->len; ++i) sum += (uint8_t)pixels->items[i];
    print_line(rb_sprintf("checksum: %u", sum & 0xffff));
  }
  rb_funcall(video, rb_intern("dispose"), 0);
  rb_funcall(get(self, "@audio"), rb_intern("dispose"), 0);
  rb_funcall(get(self, "@input"), rb_intern("dispose"), 0);
}

static VALUE run_nes(VALUE data) {
  run_t *run = (run_t *)data;
  oc_nes_t *nes = run->nes;
  nes->input->port = nes->video->port = nes->audio->port = &run->base;
  if (!oc_execute(nes, run->run)) {
    if (oc_context(nes)->error == 1) rb_memerror();
    rb_raise(rb_eRuntimeError, "Native NES run failed (check ROM bank selection)");
  }
  return Qnil;
}

static VALUE detach_drivers(VALUE data) {
  run_t *run = (run_t *)data;
  oc_nes_t *nes = run->nes;
  nes->input->port = nes->video->port = nes->audio->port = NULL;
  // Ruby exceptions bypass the C context and the translated ensure.
  oc_context_t *ctx = oc_context(nes);
  ctx->rescue = NULL;
  ctx->frame = ctx->boundary = NULL;
  if (!run->disposed) dispose_drivers(&run->base);
  return Qnil;
}

static VALUE with_drivers(VALUE self, oc_nes_t *nes, oc_nes_fn run) {
  if (nes->input->port || RTEST(get(self, "@started"))) rb_raise(rb_eRuntimeError, "NES already started");
  rb_ivar_set(self, rb_intern("@started"), Qtrue);
  run_t state = {{.input = input_tick, .video = video_tick, .audio = audio_tick, .dispose = dispose_drivers}, self, false, run, nes};
  return rb_ensure(run_nes, (VALUE)&state, detach_drivers, (VALUE)&state);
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
  if (RTEST(get(conf, "@print_fps_history")) || RTEST(get(conf, "@print_p95fps")))
    rb_ivar_set(self, rb_intern("@fps_history"), rb_ary_new());
  return rb_ary_new_from_args(2, rb_obj_freeze(image), conf);
}

void Init_optcarrot_native(void) {
  VALUE mod = rb_define_module_under(rb_path2class("Optcarrot"), "Native");
  VALUE klass = rb_define_class_under(mod, "NES", rb_cObject);
  rb_define_const(klass, "FPS", rb_const_get(rb_path2class("Optcarrot::NES"), rb_intern("FPS")));
  register_nes(mod);
  rb_define_private_method(klass, "prepare_rom", prepare_rom, -1);
}
