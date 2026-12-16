// NROM image shared by both entry points. A 16 KiB PRG bank is mirrored.
bool oc_supported(const uint8_t* h, size_t size) {
  return size >= 16 && !memcmp(h, "NES\032", 4) && (h[4] == 1 || h[4] == 2) && h[5] <= 1 && !(h[6] & ~1) && !h[7] &&
         !h[9] && size >= 16u + h[4] * 16384u + h[5] * 8192u;
}

oc_rom_t* oc_rom_load(oc_config_t* conf, oc_cpu_t* cpu, oc_ppu_t* ppu) {
  (void)ppu;
  conf->rom->cpu = cpu;
  return conf->rom;
}

typedef struct {
  oc_rom_t rom;
  bool vertical, writable;
  oc_u8_array_t prg;
  oc_u32_array_t chr;
  uint8_t program[32768];
  uint32_t characters[8192];
} oc_nrom_t;

static void oc_read_nrom(oc_nrom_t *s, const uint8_t *image) {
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
}

static void oc_connect_nrom(oc_context_t *ctx, oc_arena_t *arena, oc_nes_t *nes, oc_nrom_t *s) {
  s->rom.prg_ref = &s->prg;
  nes->ppu->chr_mem = &s->chr;
  nes->ppu->chr_mem_writable = s->writable;
  if (!s->vertical) {
    // NROM horizontal mirroring pairs adjacent nametables.
    nes->ppu->nmt_ref.items[1] = nes->ppu->nmt_mem.items[0];
    nes->ppu->nmt_ref.items[2] = nes->ppu->nmt_mem.items[1];
    oc_ppu_setup_lut(ctx, arena, nes->ppu);
  }
}
