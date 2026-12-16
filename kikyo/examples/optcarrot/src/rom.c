// Both entry points accept complete NTSC NROM images without a trainer or battery.
static size_t oc_image_size(const uint8_t *h) {
  return 16u + h[4] * 16384u + h[5] * 8192u;
}

bool oc_supported(const uint8_t* h, size_t size) {
  return size >= 16 && !memcmp(h, "NES\032", 4) && (h[4] == 1 || h[4] == 2) && h[5] <= 1 && !(h[6] & ~1) && !h[7] &&
         !h[9] && size >= oc_image_size(h);
}

oc_rom_t* oc_rom_load(oc_config_t* conf, oc_cpu_t* cpu, oc_ppu_t* ppu) {
  // ROM#initialize consumes the bytes with slice!. Keep the caller's image intact.
  oc_context_t *ctx = conf->context;
  oc_arena_t *arena = &ctx->arenas[0];
  oc_arena_t *scratch = oc_context_scratch(ctx, arena);
  oc_arena_mark_t mark = oc_arena_mark(scratch);
  const uint8_t *image = conf->image;
  size_t len = oc_image_size(image);
  oc_u8_array_t *buf = oc_u8_array_new_sized(ctx, scratch, len);
  memcpy(buf->items, image, len);
  oc_rom_initialize(ctx, arena, conf->rom, conf, cpu, ppu, oc_u8_array_new(ctx, arena), buf);
  oc_arena_release(scratch, mark);
  return conf->rom;
}

// oc_supported excludes cartridges with battery-backed RAM.
void oc_rom_load_battery(oc_rom_t *rom) { assert(!rom->battery); }
