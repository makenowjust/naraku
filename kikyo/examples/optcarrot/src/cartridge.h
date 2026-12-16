// Appended to the generated optcarrot.h for the standalone and CRuby hosts.
size_t oc_state_size(void);
bool oc_supported(const uint8_t*, size_t);

// Zero-initialize storage before its first load. Dispose it before freeing.
void oc_dispose(void*);
typedef void (*oc_init_fn)(oc_context_t*, oc_arena_t*, oc_nes_t*, oc_config_t*);
typedef void (*oc_reset_fn)(oc_context_t*, oc_arena_t*, oc_nes_t*);
oc_nes_t *oc_load_configured(void*, const uint8_t*, size_t, const oc_config_t*, oc_init_fn, oc_reset_fn);
oc_nes_t *oc_load(void*, const uint8_t*, size_t);
bool oc_frame_valid(const oc_nes_t*);

oc_context_t *oc_context(oc_nes_t*);
typedef void (*oc_step_fn)(oc_context_t*, oc_arena_t*, oc_nes_t*);
bool oc_step(oc_nes_t*, oc_step_fn);
bool oc_history_enabled(oc_nes_t*);
