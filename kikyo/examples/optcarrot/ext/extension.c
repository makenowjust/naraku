#include "values.h"
#include "core.h"
#include "bindings.h"

static VALUE nes_initialize(int argc, VALUE* argv, VALUE self) {
  rb_check_arity(argc, 0, 1);
  return c_nes_initialize(self, self, argc ? argv[0] : rb_argv);
}

static VALUE nes_reset(VALUE self) {
  return c_nes_reset(self, self);
}
static VALUE nes_step(VALUE self) {
  return c_nes_step(self, self);
}
static VALUE run_frames(VALUE self) {
  return c_nes_run(self, self);
}
static VALUE dispose(VALUE self) {
  return rb_funcall(self, rb_intern("dispose"), 0);
}

static VALUE nes_run(VALUE self) {
  VALUE config = rb_ivar_get(self, rb_intern("@conf"));
  if (RTEST(rb_funcall(config, rb_intern("stackprof_mode"), 0))) return rb_call_super(0, NULL);
  return rb_ensure(run_frames, self, dispose, self);
}

static VALUE cpu_run(VALUE self) {
  return c_cpu_run(self, self);
}

static VALUE ppu_run(VALUE self) {
  return c_ppu_run(self, self);
}

static VALUE apu_proceed(VALUE self, VALUE target) {
  return c_apu_proceed(self, self, target);
}

static VALUE apu_flush_sound(VALUE self) {
  return c_apu_flush_sound(self, self);
}

static VALUE apu_vsync(VALUE self) {
  return c_apu_vsync(self, self);
}

static VALUE mixer_sample(VALUE self) {
  return c_mixer_sample(self, self);
}

void Init_optcarrot_native(void) {
  VALUE optcarrot = rb_path2class("Optcarrot");
  VALUE nes = rb_define_module_under(optcarrot, "NativeNES");
  rb_define_private_method(nes, "initialize", nes_initialize, -1);
  rb_define_method(nes, "reset", nes_reset, 0);
  rb_define_method(nes, "step", nes_step, 0);
  rb_define_method(nes, "run", nes_run, 0);
  rb_prepend_module(rb_path2class("Optcarrot::NES"), nes);

  VALUE cpu = rb_define_module_under(optcarrot, "NativeCPU");
  rb_define_method(cpu, "run", cpu_run, 0);
  rb_prepend_module(rb_path2class("Optcarrot::CPU"), cpu);

  VALUE ppu = rb_define_module_under(optcarrot, "NativePPU");
  rb_define_method(ppu, "run", ppu_run, 0);
  rb_prepend_module(rb_path2class("Optcarrot::PPU"), ppu);

  VALUE apu = rb_define_module_under(optcarrot, "NativeAPU");
  rb_define_method(apu, "proceed", apu_proceed, 1);
  rb_define_method(apu, "flush_sound", apu_flush_sound, 0);
  rb_define_method(apu, "vsync", apu_vsync, 0);
  rb_prepend_module(rb_path2class("Optcarrot::APU"), apu);

  VALUE mixer = rb_define_module_under(optcarrot, "NativeMixer");
  rb_define_method(mixer, "sample", mixer_sample, 0);
  rb_prepend_module(rb_path2class("Optcarrot::APU::Mixer"), mixer);
}
