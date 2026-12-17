struct oc_audio_t {
  oc_audio_spec_t spec;
};

struct oc_config_t {
  oc_context_t *context;
  const uint8_t *image;
  bool sprite_limit;
  oc_audio_t audio;
};

struct oc_video_t {
  oc_i32_array_t palette;
  int32_t colors[4097];
};

oc_config_t* oc_config_new(oc_config_t* conf) { return conf; }
uint32_t oc_config_frames(oc_config_t* conf) { return 0; }
bool oc_config_sprite_limit(oc_config_t* conf) { return conf->sprite_limit; }
bool oc_config_print_fps_history(oc_config_t* conf) { return false; }
bool oc_config_print_p95fps(oc_config_t* conf) { return false; }
_Noreturn void oc_config_fatal(oc_config_t* conf, oc_u8_array_t* message) { abort(); }

oc_rom_ref_t oc_rom_load(oc_config_t* conf, oc_cpu_t* cpu, oc_ppu_t* ppu) {
  oc_rom_ref_t rom = oc_rom_from_image(conf->context, conf, cpu, ppu, conf->image);
  conf->image = NULL;
  return rom;
}

oc_drivers_t oc_driver_load(oc_config_t* conf) {
  oc_context_t *ctx = conf->context;
  oc_video_t *video = oc_context_alloc(ctx, &ctx->arenas[0], sizeof(*video));
  for (int i = 0; i <= 4096; i++) video->colors[i] = i;
  video->palette = (oc_i32_array_t){video->colors, 4097, 4097};
  return (oc_drivers_t){.video = video, .audio = &conf->audio};
}

oc_i32_array_t* oc_video_palette(oc_video_t* video) { return &video->palette; }
oc_audio_spec_t oc_audio_spec(oc_audio_t* audio) { return audio->spec; }
void oc_input_tick(oc_input_t* input, uint64_t frame, oc_pads_t* pads) {}
double oc_video_tick(oc_video_t* video, oc_i32_array_t* pixels) { return 0.0; }
void oc_audio_tick(oc_audio_t* audio, oc_i32_array_t* samples) {}
void oc_nes_dispose(oc_nes_t* nes) {}
