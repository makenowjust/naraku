#include "config.h"

static void mark_config(void *data) {
  oc_config_t *conf = data;
  rb_gc_mark(conf->object);
  rb_gc_mark(conf->image);
  rb_gc_mark(conf->video.object);
  rb_gc_mark(conf->video.fps);
  rb_gc_mark(conf->video.history);
  rb_gc_mark(conf->audio.object);
  rb_gc_mark(conf->input.object);
  rb_gc_mark(conf->input.handle);
  rb_gc_mark(conf->input.buttons);
}

static const rb_data_type_t config_type = {
  .wrap_struct_name = "Optcarrot::Native::Config",
  .function = {.dmark = mark_config, .dfree = RUBY_TYPED_DEFAULT_FREE},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

oc_config_t *native_config(VALUE value) {
  return rb_check_typeddata(value, &config_type);
}

VALUE native_config_new(VALUE klass, VALUE object) {
  rb_funcall(klass, rb_intern("validate_config!"), 1, object);
  oc_config_t *conf;
  VALUE value = TypedData_Make_Struct(rb_cObject, oc_config_t, &config_type, conf);
  conf->object = object;
  conf->image = rb_funcall(klass, rb_intern("read_rom"), 1, object);
  Check_Type(conf->image, T_STRING);
  rb_obj_freeze(conf->image);
  if (!oc_supported((const uint8_t *)RSTRING_PTR(conf->image), RSTRING_LEN(conf->image)))
    rb_raise(rb_eNotImpError, "Unsupported NES ROM");

  conf->sprite_limit = RTEST(rb_funcall(object, rb_intern("sprite_limit"), 0));
  // NES#step reads these flags on every frame. Config is fixed for one run.
  conf->print_history = RTEST(rb_funcall(object, rb_intern("print_fps_history"), 0));
  conf->print_p95 = RTEST(rb_funcall(object, rb_intern("print_p95fps"), 0));
  conf->verbose = NUM2INT(rb_funcall(object, rb_intern("loglevel"), 0)) >= 2;
  return value;
}

oc_config_t *oc_config_new(oc_config_t *conf) { return conf; }
uint32_t oc_config_frames(oc_config_t *conf) {
  return NUM2UINT(rb_funcall(conf->object, rb_intern("frames"), 0));
}
bool oc_config_sprite_limit(oc_config_t *conf) { return conf->sprite_limit; }
bool oc_config_print_fps_history(oc_config_t *conf) { return conf->print_history; }
bool oc_config_print_p95fps(oc_config_t *conf) { return conf->print_p95; }

_Noreturn void oc_config_fatal(oc_config_t *conf, oc_u8_array_t *message) {
  VALUE text = rb_str_new((const char *)message->items, message->len);
  rb_funcall(conf->object, rb_intern("fatal"), 1, text);
  rb_exc_raise(rb_exc_new_str(rb_eRuntimeError, text));
}

oc_rom_ref_t oc_rom_load(oc_config_t *conf, oc_cpu_t *cpu, oc_ppu_t *ppu) {
  return oc_rom_from_image(conf->context, conf, cpu, ppu, (const uint8_t *)RSTRING_PTR(conf->image));
}
