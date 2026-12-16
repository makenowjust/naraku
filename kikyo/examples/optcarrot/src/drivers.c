void oc_nes_dispose(oc_nes_t *nes) {
  driver_port_t *port = nes->input->port;
  if (port && port->dispose) port->dispose(port, nes);
}

// Config and all driver storage share the lifetime of the NES arena.
oc_config_t *oc_configure(oc_context_t *ctx, oc_arena_t *arena, const uint8_t *image, driver_port_t *port) {
  typedef struct {
    oc_config_t config;
    oc_input_t input;
    oc_video_t video;
    oc_audio_t audio;
    oc_i32_array_t palette;
    int32_t colors[4097];
  } drivers_t;
  drivers_t *s = oc_context_alloc(ctx, arena, sizeof(*s));
  for (int i = 0; i <= 4096; i++) s->colors[i] = i;
  s->palette = (oc_i32_array_t){s->colors, 4097, 4097};
  s->video = (oc_video_t){&s->palette, port};
  s->audio = (oc_audio_t){{44100, 16}, port};
  s->input = (oc_input_t){port};
  s->config = (oc_config_t){.drivers = {&s->video, &s->audio, &s->input}, .context = ctx, .image = image};
  return &s->config;
}

oc_config_t* oc_config_new(oc_config_t* conf) { return conf; }
oc_drivers_t oc_driver_load(oc_config_t* conf) { return conf->drivers; }

uint32_t oc_config_frames(oc_config_t* conf) { return conf->frames; }
bool oc_config_print_fps_history(oc_config_t* conf) { return conf->print_fps_history; }
bool oc_config_print_p95fps(oc_config_t* conf) { return conf->print_p95fps; }
_Noreturn void oc_config_fatal(oc_config_t* conf, oc_u8_array_t* message) {
  (void)conf;
  (void)message;
  abort();
}

oc_i32_array_t* oc_video_palette(oc_video_t* video) { return video->palette; }
oc_audio_spec_t oc_audio_spec(oc_audio_t* audio) { return audio->spec; }

void oc_input_tick(oc_input_t* input, uint64_t frame, oc_pads_t* pads) {
  (void)pads;
  if (input->port) input->port->input(input->port, frame);
}
double oc_video_tick(oc_video_t* video, oc_i32_array_t* pixels) {
  return video->port ? video->port->video(video->port, pixels) : 0.0;
}
void oc_audio_tick(oc_audio_t* audio, oc_i32_array_t* samples) {
  if (audio->port) audio->port->audio(audio->port, samples);
}
