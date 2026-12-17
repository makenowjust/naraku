#include "config.h"

static oc_config_t *config_from_ruby(oc_context_t *ctx, oc_arena_t *arena, VALUE value) {
  oc_config_t *conf = native_config(value);
  conf->context = ctx;
  return conf;
}

#include "bindings.h"

oc_nes_t *native_nes(VALUE handle) {
  return &c_oc_nes_get(handle)->instance;
}

static VALUE initialize_nes(VALUE config) {
  return c_nes_new(Qnil, config);
}

static VALUE nes_new(VALUE klass, VALUE config) {
  oc_config_t *conf = native_config(config);
  if (conf->context || NIL_P(conf->image)) rb_raise(rb_eRuntimeError, "Config already used");
  int state;
  VALUE handle = rb_protect(initialize_nes, config, &state);
  conf->context = NULL;
  conf->image = Qnil;
  if (state) {
    dispose_drivers((VALUE)conf);
    rb_jump_tag(state);
  }
  return handle;
}

static VALUE run_nes(VALUE handle) {
  return c_nes_run(Qnil, handle);
}

static VALUE nes_run(VALUE klass, VALUE handle) {
  oc_config_t *conf = native_nes(handle)->conf;
  if (conf->started) rb_raise(rb_eRuntimeError, "NES already started");
  conf->started = true;
  conf->input.handle = handle;
  // A Ruby driver exception can unwind past the translated ensure.
  return rb_ensure(run_nes, handle, dispose_drivers, (VALUE)conf);
}

void Init_optcarrot_native(void) {
  VALUE klass = rb_define_class_under(rb_path2class("Optcarrot"), "Native", rb_cObject);
  rb_define_singleton_method(klass, "config_new", native_config_new, 1);
  rb_define_singleton_method(klass, "nes_new", nes_new, 1);
  rb_define_singleton_method(klass, "nes_run", nes_run, 1);
}
