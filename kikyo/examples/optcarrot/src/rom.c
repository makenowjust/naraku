// Both entry points accept complete NTSC iNES images without a trainer or battery.
static size_t oc_image_size(const uint8_t *h) {
  return 16u + h[4] * 16384u + h[5] * 8192u;
}

bool oc_supported(const uint8_t* h, size_t size) {
  if (size < 16 || memcmp(h, "NES\032", 4) || (h[6] & 14) || h[7] || h[9] || size < oc_image_size(h))
    return false;
  switch (h[6] >> 4) {
    case 0: return (h[4] == 1 || h[4] == 2) && h[5] <= 1;
    case 1: return h[4] >= 2 && h[4] <= 32 && h[5] <= 16;
    case 2: return h[4] >= 1 && h[4] <= 8 && h[5] <= 1;
    case 4: return h[4] >= 2 && h[4] <= 32 && h[5] <= 32;
    case 3: return (h[4] == 1 || h[4] == 2) && h[5] <= 4;
    default: return false;
  }
}

oc_rom_ref_t oc_rom_load(oc_config_t* conf, oc_cpu_t* cpu, oc_ppu_t* ppu) {
  // ROM#initialize consumes the bytes with slice!. Keep the caller's image intact.
  oc_context_t *ctx = conf->context;
  oc_arena_t *arena = &ctx->arenas[0];
  oc_arena_t *scratch = oc_context_scratch(ctx, arena);
  oc_arena_mark_t mark = oc_arena_mark(scratch);
  const uint8_t *image = conf->image;
  size_t len = oc_image_size(image);
  oc_u8_array_t *buf = oc_u8_array_new_sized(ctx, scratch, len);
  memcpy(buf->items, image, len);
  oc_u8_array_t *name = oc_u8_array_new(ctx, arena);
  oc_rom_ref_t ref = {0};
  switch (image[6] >> 4) {
#define LOAD(id, tag_name, type) case id: { \
    oc_##type##_t *rom = oc_context_alloc(ctx, arena, sizeof(*rom)); \
    memset(rom, 0, sizeof(*rom)); \
    oc_##type##_initialize(ctx, arena, rom, conf, cpu, ppu, name, buf); \
    ref.tag = OC_ROM_REF_##tag_name; \
    ref.as.type = rom; \
    break; \
  }
    LOAD(0, ROM, rom)
    LOAD(1, MMC1, mmc1)
    LOAD(2, UX_ROM, ux_rom)
    LOAD(3, CNROM, cnrom)
    LOAD(4, MMC3, mmc3)
#undef LOAD
    default: abort();
  }
  oc_arena_release(scratch, mark);
  conf->image = NULL;
  oc_cpu_read_handler_t *open_bus = oc_context_alloc(ctx, arena, sizeof(*open_bus));
  *open_bus = (oc_cpu_read_handler_t){
    .tag = OC_CPU_READ_HANDLER_OPTCARROT_CPU_PEEK_NOP, .as.optcarrot_cpu_peek_nop = cpu
  };
  cpu->fetch->fallback = open_bus;
  cpu->store->fallback = &cpu->poke_nop;
  return ref;
}

// Battery-backed ROMs are rejected before initialization.
void oc_rom_load_battery(oc_rom_t *rom) { assert(!rom->battery); }
void oc_mmc3_load_battery(oc_mmc3_t *rom) { assert(!rom->battery); }
void oc_mmc1_load_battery(oc_mmc1_t *rom) { assert(!rom->battery); }
void oc_ux_rom_load_battery(oc_ux_rom_t *rom) { assert(!rom->battery); }
void oc_cnrom_load_battery(oc_cnrom_t *rom) { assert(!rom->battery); }
