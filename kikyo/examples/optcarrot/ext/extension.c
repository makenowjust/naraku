#include "ruby.h"
#include "optcarrot.h"
#include <time.h>

static VALUE get(VALUE self, const char* name) {
  return rb_ivar_get(self, rb_intern(name));
}

static void free_nes(void *ptr) {
  oc_dispose(ptr);
  ruby_xfree(ptr);
}

static size_t nes_size(const void *ptr) { return oc_state_size(); }

static const rb_data_type_t nes_type = {
  .wrap_struct_name = "Optcarrot::NES",
  .function = {.dfree = free_nes, .dsize = nes_size},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static oc_nes_t *nes_ptr(VALUE handle) {
  return rb_check_typeddata(handle, &nes_type);
}

static VALUE load_nes(oc_init_fn init, VALUE owner) {
  VALUE conf = get(owner, "@conf");
  oc_config_t options = {
    .frames = NUM2UINT(get(conf, "@frames")),
    .print_fps_history = RTEST(get(conf, "@print_fps_history")),
    .print_p95fps = RTEST(get(conf, "@print_p95fps")),
  };
  VALUE image = rb_funcall(owner, rb_intern("rom_image"), 0);
  Check_Type(image, T_STRING);
  if (!oc_supported((const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image)))
    rb_raise(rb_eNotImpError, "Unsupported NES ROM");

  VALUE handle = TypedData_Wrap_Struct(rb_cObject, &nes_type, NULL);
  RTYPEDDATA_DATA(handle) = ruby_xcalloc(1, oc_state_size());
  if (!oc_load_configured(nes_ptr(handle), (const uint8_t*)RSTRING_PTR(image), RSTRING_LEN(image), &options, init, NULL))
    rb_raise(rb_eRuntimeError, "Could not initialize NES");
  rb_ivar_set(handle, rb_intern("@owner"), owner);
  return handle;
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
  bool disposed;
  oc_nes_fn run;
  oc_nes_t *nes;
} run_t;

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

static void dispose_drivers(driver_port_t *port) {
  run_t *run = (run_t *)port;
  run->disposed = true;
  VALUE self = run->owner, conf = get(self, "@conf"), video = get(self, "@video");
  VALUE checksum = Qnil;
  if (RTEST(get(conf, "@print_video_checksum")) && rb_obj_class(video) == rb_path2class("Optcarrot::Video")) {
    oc_i32_array_t *pixels = &run->nes->ppu->output_pixels;
    unsigned sum = 0;
    for (size_t i = 0; i < pixels->len; ++i) sum += (uint8_t)pixels->items[i];
    checksum = UINT2NUM(sum & 0xffff);
  }
  rb_funcall(self, rb_intern("dispose"), 1, checksum);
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

static VALUE with_drivers(oc_nes_fn run, VALUE handle) {
  oc_nes_t *nes = nes_ptr(handle);
  VALUE owner = get(handle, "@owner");
  if (nes->input->port || RTEST(get(handle, "@started"))) rb_raise(rb_eRuntimeError, "NES already started");
  rb_ivar_set(handle, rb_intern("@started"), Qtrue);
  run_t state = {{.input = input_tick, .video = video_tick, .audio = audio_tick, .dispose = dispose_drivers}, owner, false, run, nes};
  VALUE result = rb_ensure(run_nes, (VALUE)&state, detach_drivers, (VALUE)&state);
  RB_GC_GUARD(handle);
  return result;
}

#include "bindings.h"

void Init_optcarrot_native(void) {
  register_nes(rb_define_module_under(rb_path2class("Optcarrot"), "Native"));
}
