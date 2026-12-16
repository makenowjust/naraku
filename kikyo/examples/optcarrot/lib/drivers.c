// The host supplies a configured cartridge and devices before NES#initialize.
oc_config_t* oc_config_new(oc_config_t* conf) { return conf; }
oc_devices_t oc_driver_load(oc_config_t* conf) { return conf->devices; }
oc_rom_t* oc_rom_load(oc_config_t* conf, oc_cpu_t* cpu, oc_ppu_t* ppu) {
  (void)ppu;
  conf->rom->cpu = cpu;
  return conf->rom;
}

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
double oc_video_tick(oc_video_t* video, oc_i32_bounded_array_t* pixels) {
  return video->port ? video->port->video(video->port, pixels) : 0.0;
}
void oc_audio_tick(oc_audio_t* audio, oc_i32_bounded_array_t* samples) {
  if (audio->port) audio->port->audio(audio->port, samples);
}
