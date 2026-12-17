#include "config.h"
#include <time.h>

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
  return result;
}

// Match Video#tick without materializing the output array on headless runs.
static VALUE video_time(VALUE video) {
  struct timespec now;
  if (clock_gettime(CLOCK_MONOTONIC, &now)) rb_sys_fail("clock_gettime");
  double timestamp = (double)now.tv_sec + (double)now.tv_nsec / 1e9;
  VALUE times = rb_ivar_get(video, rb_intern("@times"));
  Check_Type(times, T_ARRAY);
  rb_ary_push(times, DBL2NUM(timestamp));
  if (RARRAY_LEN(times) > 10) rb_ary_shift(times);
  long n = RARRAY_LEN(times);
  return n < 2 ? INT2FIX(0) : DBL2NUM((n - 1) / (timestamp - NUM2DBL(rb_ary_entry(times, 0))));
}

// Only custom input drivers need a Ruby receiver for button events.
static VALUE keydown(VALUE self, VALUE index, VALUE button) {
  oc_nes_t *nes = native_nes(rb_ivar_get(self, rb_intern("@nes")));
  return UINT2NUM(oc_pads_keydown(nes->pads, controller_index(index), button_index(button)));
}

static VALUE keyup(VALUE self, VALUE index, VALUE button) {
  oc_nes_t *nes = native_nes(rb_ivar_get(self, rb_intern("@nes")));
  return UINT2NUM(oc_pads_keyup(nes->pads, controller_index(index), button_index(button)));
}

oc_drivers_t oc_driver_load(oc_config_t *conf) {
  VALUE drivers = rb_funcall(rb_path2class("Optcarrot::Driver"), rb_intern("load"), 1, conf->object);
  Check_Type(drivers, T_ARRAY);
  if (RARRAY_LEN(drivers) != 3) rb_raise(rb_eArgError, "expected video, audio and input");
  conf->video.object = rb_ary_entry(drivers, 0);
  conf->audio.object = rb_ary_entry(drivers, 1);
  conf->input.object = rb_ary_entry(drivers, 2);
  conf->audio.config = conf;
  // Keep PPU pixels as indices. Ruby palettes can contain RGB arrays or packed colors.
  oc_context_t *ctx = conf->context;
  int32_t *indices = oc_context_alloc(ctx, &ctx->arenas[0], 4097 * sizeof(int32_t));
  for (int i = 0; i <= 4096; i++) indices[i] = i;
  conf->video.palette = (oc_i32_array_t){indices, 4097, 4097};
  conf->video.history = conf->print_history || conf->print_p95 ? rb_ary_new() : Qnil;
  return (oc_drivers_t){&conf->video, &conf->audio, &conf->input};
}

oc_audio_spec_t oc_audio_spec(oc_audio_t *audio) {
  VALUE spec = rb_funcall(audio->object, rb_intern("spec"), 0);
  Check_Type(spec, T_ARRAY);
  // Drivers can negotiate a different format from the requested one.
  int64_t rate = NUM2LL(rb_ary_entry(spec, 0)), bits = NUM2LL(rb_ary_entry(spec, 1));
  if (rate < 11050 || rate > UINT32_MAX || (bits != 8 && bits != 16))
    rb_raise(rb_eNotImpError, "Unsupported audio driver format");
  audio->samples_per_frame = rate / 60;
  return (oc_audio_spec_t){(uint32_t)rate, (uint32_t)bits};
}

oc_i32_array_t *oc_video_palette(oc_video_t *video) {
  return &video->palette;
}

void oc_input_tick(oc_input_t *input, uint64_t frame, oc_pads_t *pads) {
  rb_thread_check_ints();
  input->frame = frame;
  if (CLASS_OF(input->object) == rb_path2class("Optcarrot::Input")) return;
  if (!input->buttons) {
    VALUE buttons = rb_obj_alloc(rb_cObject);
    rb_ivar_set(buttons, rb_intern("@nes"), input->handle);
    rb_define_singleton_method(buttons, "keydown", keydown, 2);
    rb_define_singleton_method(buttons, "keyup", keyup, 2);
    input->buttons = buttons;
  }
  rb_funcall(input->object, rb_intern("tick"), 2, ULL2NUM(frame), input->buttons);
}

double oc_video_tick(oc_video_t *video, oc_i32_array_t *pixels) {
  if (pixels->len != 256 * 240) rb_raise(rb_eRuntimeError, "Unexpected native video size");
  VALUE object = video->object;
  VALUE fps = CLASS_OF(object) == rb_path2class("Optcarrot::Video")
                ? video_time(object)
                : rb_funcall(object, rb_intern("tick"), 1, output(pixels, rb_funcall(object, rb_intern("palette"), 0)));
  video->fps = fps;
  if (!NIL_P(video->history)) rb_ary_push(video->history, fps);
  return RB_FLOAT_TYPE_P(fps) ? RFLOAT_VALUE(fps) : FIXNUM_P(fps) ? (double)FIX2LONG(fps) : 0.0;
}

void oc_audio_tick(oc_audio_t *audio, oc_i32_array_t *samples) {
  if (samples->len != audio->samples_per_frame) rb_raise(rb_eRuntimeError, "Unexpected native audio size");
  if (CLASS_OF(audio->object) != rb_path2class("Optcarrot::Audio"))
    rb_funcall(audio->object, rb_intern("tick"), 1, output(samples, Qnil));
  oc_config_t *conf = audio->config;
  if (conf->verbose)
    rb_funcall(conf->object, rb_intern("info"), 1, rb_sprintf("frame %llu", (unsigned long long)conf->input.frame + 1));
}

void oc_nes_dispose(oc_nes_t *nes) {
  oc_config_t *conf = nes->conf;
  VALUE checksum = Qnil;
  if (RTEST(rb_funcall(conf->object, rb_intern("print_video_checksum"), 0)) &&
      rb_obj_class(nes->video->object) == rb_path2class("Optcarrot::Video")) {
    oc_i32_array_t *pixels = &nes->ppu->output_pixels;
    unsigned sum = 0;
    for (size_t i = 0; i < pixels->len; ++i) sum += (uint8_t)pixels->items[i];
    checksum = UINT2NUM(sum & 0xffff);
  }
  rb_funcall(rb_path2class("Optcarrot::Native"), rb_intern("report"), 4,
             conf->object, nes->video->fps, nes->video->history, checksum);
}

static VALUE dispose(VALUE object) {
  if (RTEST(object)) rb_funcall(object, rb_intern("dispose"), 0);
  return Qnil;
}

static VALUE dispose_audio_and_input(VALUE data) {
  oc_config_t *conf = (oc_config_t *)data;
  return rb_ensure(dispose, conf->audio.object, dispose, conf->input.object);
}

VALUE dispose_drivers(VALUE data) {
  oc_config_t *conf = (oc_config_t *)data;
  conf->input.handle = Qnil;
  return rb_ensure(dispose, conf->video.object, dispose_audio_and_input, data);
}
