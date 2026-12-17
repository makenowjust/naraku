// The standalone executable owns the NES and context. The extension
// creates the same pair using Kikyo's generated TypedData bindings.
typedef struct {
  oc_nes_t nes;
  oc_context_t context;
} oc_state_t;

size_t oc_state_size(void) { return sizeof(oc_state_t); }

void oc_dispose(void *storage) {
  if (storage) oc_context_free(&((oc_state_t *)storage)->context);
}

typedef struct {
  oc_nes_t *nes;
  const uint8_t *image;
  oc_options_t options;
} oc_boot_t;

static void oc_setup(oc_context_t *ctx, void *data) {
  oc_boot_t *boot = data;
  oc_arena_t *arena = &ctx->arenas[0];
  oc_config_t *conf = oc_context_alloc(ctx, arena, sizeof(*conf));
  *conf = (oc_config_t){
    .context = ctx, .image = boot->image,
    .sprite_limit = boot->options.sprite_limit, .audio.spec = boot->options.audio
  };
  oc_nes_init(ctx, arena, boot->nes, conf);
  oc_nes_reset(ctx, arena, boot->nes);
}

oc_nes_t* oc_load(void* state, const uint8_t* image, size_t size) {
  return oc_load_with_options(state, image, size, OC_DEFAULT_OPTIONS);
}

oc_nes_t* oc_load_with_options(void* state, const uint8_t* image, size_t size, oc_options_t options) {
  if (!oc_options_valid(options) || !oc_supported(image, size)) return NULL;
  oc_state_t *s = state;
  oc_dispose(s);
  *s = (oc_state_t){0};
  oc_boot_t boot = {&s->nes, image, options};
  if (oc_context_run(&s->context, oc_setup, &boot)) return NULL;
  return &s->nes;
}

bool oc_frame_valid(const oc_nes_t* nes) {
  return nes->ppu->output_pixels.len == 256 * 240 && nes->apu->output.len == nes->audio->spec.rate / 60;
}


oc_context_t *oc_context(oc_nes_t *nes) { return nes->conf->context; }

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
