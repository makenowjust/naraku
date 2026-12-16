// NROM image shared by both entry points. A 16 KiB PRG bank is mirrored.
bool oc_supported(const uint8_t* h, size_t size) {
  return size >= 16 && !memcmp(h, "NES\032", 4) && (h[4] == 1 || h[4] == 2) && h[5] <= 1 && !(h[6] & ~1) && !h[7] &&
         !h[9] && size >= 16u + h[4] * 16384u + h[5] * 8192u;
}

oc_nes_t* oc_load(void* state, const uint8_t* image, size_t size) {
  if (!oc_supported(image, size)) return NULL;
  oc_nes_t* nes = oc_reset(state, image[6] & 1);
  if (!nes) return NULL;
  const uint8_t* prg = image + 16;
  size_t len = image[4] * 16384;
  memcpy(nes->rom->prg_ref->items, prg, len);
  if (image[4] == 1) memcpy(nes->rom->prg_ref->items + len, prg, len);
  nes->ppu->chr_mem_writable = !image[5];
  if (image[5]) {
    for (size_t i = 0; i < nes->ppu->chr_mem->len; i++) nes->ppu->chr_mem->items[i] = prg[len + i];
  }
  oc_cpu_boot(nes->cpu);
  return nes;
}

bool oc_frame_valid(const oc_nes_t* nes) {
  const oc_i32_bounded_array_t* video = nes->ppu->output_pixels;
  const oc_i32_bounded_array_t* audio = nes->apu->output;
  return !nes->ppu->sp_map->invalid && !video->invalid && !audio->invalid && !nes->apu->buffer->invalid &&
         video->len == 256 * 240 && audio->len == 735;
}
