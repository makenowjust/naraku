// The host owns the cartridge image and driver ports.
// The translated constructors allocate CPU, APU, PPU and Pads state in the machine arena.
typedef struct {
  oc_nes_t machine;
  oc_context_t context;
  oc_config_t config;
  oc_input_t input;
  oc_video_t video;
  oc_audio_t audio;
  oc_rom_t rom;
  bool vertical, writable;
  oc_cpu_read_handler_t open_bus;
  oc_u8_array_t prg;
  oc_u32_array_t chr;
  oc_i32_array_t palette;
  uint8_t program[32768];
  uint32_t characters[8192];
  int32_t colors[4097];
} oc_state_t;

_Static_assert(offsetof(oc_state_t, machine) == 0, "TypedData points to the embedded NES");
size_t oc_state_size(void) { return sizeof(oc_state_t); }

void oc_dispose(void *storage) {
  if (storage) oc_context_free(&((oc_state_t *)storage)->context);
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
  oc_nes_t *nes = &s->machine;
  for (int i = 0; i <= 4096; i++) s->colors[i] = i;
  s->palette = (oc_i32_array_t){s->colors, 4097, 4097};
  s->video.palette = &s->palette;
  s->audio.spec = (oc_audio_spec_t){44100, 16};
  s->config.drivers = (oc_drivers_t){&s->video, &s->audio, &s->input};
  s->config.rom = &s->rom;
  boot->init(ctx, arena, nes, &s->config);

  s->rom.prg_ref = &s->prg;
  nes->ppu->chr_mem = &s->chr;
  nes->ppu->chr_mem_writable = s->writable;
  s->open_bus = (oc_cpu_read_handler_t){
    .tag = OC_CPU_READ_HANDLER_OPTCARROT_CPU_PEEK_NOP, .as.optcarrot_cpu_peek_nop = nes->cpu
  };
  nes->cpu->fetch->fallback = &s->open_bus;
  nes->cpu->store->fallback = &nes->cpu->poke_nop;
  if (!s->vertical) {
    // NROM horizontal mirroring pairs adjacent nametables.
    nes->ppu->nmt_ref.items[1] = nes->ppu->nmt_mem.items[0];
    nes->ppu->nmt_ref.items[2] = nes->ppu->nmt_mem.items[1];
    oc_ppu_setup_lut(ctx, arena, nes->ppu);
  }
  boot->reset(ctx, arena, nes);
}

// NROM image shared by both entry points. A 16 KiB PRG bank is mirrored.
bool oc_supported(const uint8_t* h, size_t size) {
  return size >= 16 && !memcmp(h, "NES\032", 4) && (h[4] == 1 || h[4] == 2) && h[5] <= 1 && !(h[6] & ~1) && !h[7] &&
         !h[9] && size >= 16u + h[4] * 16384u + h[5] * 8192u;
}

oc_nes_t* oc_load_configured(void* state, const uint8_t* image, size_t size, const oc_config_t *options,
                             oc_init_fn init, oc_reset_fn reset) {
  if (!oc_supported(image, size)) return NULL;
  oc_state_t *s = state;
  oc_config_t config = options ? *options : (oc_config_t){0};
  oc_dispose(s);
  memset(s, 0, sizeof(*s));
  s->config = config;
  s->vertical = image[6] & 1;
  s->prg = (oc_u8_array_t){s->program, 32768, 32768};
  s->chr = (oc_u32_array_t){s->characters, 8192, 8192};
  s->writable = !image[5];
  const uint8_t* prg = image + 16;
  size_t len = image[4] * 16384;
  memcpy(s->program, prg, len);
  if (image[4] == 1) memcpy(s->program + len, prg, len);
  if (image[5]) {
    for (size_t i = 0; i < s->chr.len; i++) s->characters[i] = prg[len + i];
  }
  oc_boot_t boot = {s, init, reset};
  if (oc_context_run(&s->context, oc_setup, &boot)) return NULL;
  return &s->machine;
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
  oc_step_fn step;
} oc_frame_t;

static void oc_run_frame(oc_context_t *ctx, void *data) {
  oc_frame_t *frame = data;
  frame->step(ctx, &ctx->arenas[0], frame->nes);
}

bool oc_step(oc_nes_t *nes, oc_step_fn step) {
  oc_frame_t frame = {nes, step};
  return oc_context_run(oc_context(nes), oc_run_frame, &frame) == 0;
}
