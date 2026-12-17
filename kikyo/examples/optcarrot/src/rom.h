#define OC_MAX_IMAGE_SIZE (16 + 32 * 16384 + 32 * 8192)
bool oc_supported(const uint8_t* image, size_t size);
oc_rom_ref_t oc_rom_from_image(oc_context_t *, oc_config_t *, oc_cpu_t *, oc_ppu_t *, const uint8_t *);
