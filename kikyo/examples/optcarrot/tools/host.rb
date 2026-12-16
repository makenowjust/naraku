# frozen_string_literal: true

# Native expressions for the custom entries in sig/host.rbs.
HOST_EXPRESSIONS = {
  nrom: 'RTEST(rb_ivar_get(unbox(x0), rb_intern("kikyo_cartridge")))',
  native_steps: 'CLASS_OF(unbox(x0)) == rb_path2class("Optcarrot::NES")',
  finish_cpu: 'finish_cpu(x0)',
  setup_frame: 'setup_frame(x0, x1)',
  run: 'cpu_run(unbox(x0))',
  finish_audio: 'apu_vsync(unbox(x0))',
  finish_ppu: 'finish_ppu(x0)',
  history: 'RTEST(unbox(host_fps_history(x0)))',
  deliver: 'box(deliver_frame(unbox(x0)))',
  index: 'box(LONG2FIX((long)x0))',
  index_value: '(uint32_t)FIX2LONG(unbox(x0))',
  finished: 'RTEST(rb_equal(unbox(host_frame_target(x0)), ULL2NUM(host_frame(x0))))',
  log_frame: 'rb_funcall(unbox(host_conf(x0)), rb_intern("info"), 1, rb_sprintf("frame %llu", (unsigned long long)host_frame(x0)))',
  reload: 'rb_ivar_get(unbox(x0), rb_intern("@status")) == ID2SYM(rb_intern("reload"))',
  set_reload: 'rb_ivar_set(unbox(x0), rb_intern("@status"), ID2SYM(x1 ? rb_intern("reload") : rb_intern("counting")))',
  draw: 'ppu_run(unbox(x0))',
  clear_phase: 'rb_ivar_set(unbox(x0), rb_intern("@sp_phase"), Qnil)',
}.freeze
