// The host owns the cartridge image and driver ports.
// The translated constructors allocate CPU, APU, PPU and Pads state in the NES arena.
typedef struct {
  oc_nes_t nes;
  oc_context_t context;
  oc_arena_t lut;
  oc_config_t config;
  oc_input_t input;
  oc_video_t video;
  oc_audio_t audio;
  oc_cpu_read_handler_t open_bus;
  oc_i32_array_t palette;
  int32_t colors[4097];
} oc_state_t;

_Static_assert(offsetof(oc_state_t, nes) == 0, "TypedData points to the embedded NES");
size_t oc_state_size(void) { return sizeof(oc_state_t); }

void oc_dispose(void *storage) {
  if (!storage) return;
  oc_state_t *s = storage;
  oc_arena_release(&s->lut, 0);
  oc_context_free(&s->context);
}

// setup_lut replaces all three tables. No other PPU fields retain their rows.
oc_arena_t *oc_lut_arena(oc_context_t *ctx) {
  oc_state_t *s = (oc_state_t *)((char *)ctx - offsetof(oc_state_t, context));
  oc_arena_release(&s->lut, 0);
  return &s->lut;
}

typedef struct {
  oc_state_t *state;
  oc_init_fn init;
  oc_reset_fn reset;
} oc_boot_t;

static void oc_setup(oc_context_t *ctx, void *data) {
  oc_boot_t *boot = data;
  oc_state_t *s = boot->state;
  oc_arena_t *arena = &ctx->arenas[0];
  oc_nes_t *nes = &s->nes;
  for (int i = 0; i <= 4096; i++) s->colors[i] = i;
  s->palette = (oc_i32_array_t){s->colors, 4097, 4097};
  s->video.palette = &s->palette;
  s->audio.spec = (oc_audio_spec_t){44100, 16};
  s->config.drivers = (oc_drivers_t){&s->video, &s->audio, &s->input};
  s->config.context = ctx;
  boot->init(ctx, arena, nes, &s->config);

  s->config.image = NULL;
  s->open_bus = (oc_cpu_read_handler_t){
    .tag = OC_CPU_READ_HANDLER_OPTCARROT_CPU_PEEK_NOP, .as.optcarrot_cpu_peek_nop = nes->cpu
  };
  nes->cpu->fetch->fallback = &s->open_bus;
  nes->cpu->store->fallback = &nes->cpu->poke_nop;
  if (boot->reset) boot->reset(ctx, arena, nes);
}

oc_nes_t* oc_load_configured(void* state, const uint8_t* image, size_t size, const oc_config_t *options,
                             oc_init_fn init, oc_reset_fn reset) {
  if (!oc_supported(image, size)) return NULL;
  oc_state_t *s = state;
  oc_config_t config = options ? *options : (oc_config_t){0};
  oc_dispose(s);
  memset(s, 0, sizeof(*s));
  s->config = config;
  s->config.image = image;
  oc_boot_t boot = {s, init, reset};
  if (oc_context_run(&s->context, oc_setup, &boot)) return NULL;
  return &s->nes;
}

oc_nes_t* oc_load(void* state, const uint8_t* image, size_t size) {
  return oc_load_configured(state, image, size, NULL, oc_nes_init, oc_nes_reset);
}

bool oc_frame_valid(const oc_nes_t* nes) {
  return nes->ppu->output_pixels.len == 256 * 240 && nes->apu->output.len == 735;
}

bool oc_history_enabled(oc_nes_t *nes) { return oc_nes_save_fps_history(nes); }

oc_context_t *oc_context(oc_nes_t *nes) { return &((oc_state_t *)nes)->context; }

typedef struct {
  oc_nes_t *nes;
  oc_nes_fn method;
} oc_call_t;

static void oc_call_nes(oc_context_t *ctx, void *data) {
  oc_call_t *call = data;
  call->method(ctx, &ctx->arenas[0], call->nes);
}

bool oc_execute(oc_nes_t *nes, oc_nes_fn method) {
  oc_call_t call = {nes, method};
  return oc_context_run(oc_context(nes), oc_call_nes, &call) == 0;
}
