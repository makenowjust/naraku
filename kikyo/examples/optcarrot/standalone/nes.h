// Appended to the generated optcarrot.h for the standalone runner.
#ifndef OC_STANDALONE_NES_H
#define OC_STANDALONE_NES_H

typedef struct {
  bool sprite_limit;
  oc_audio_spec_t audio;
} oc_options_t;

#define OC_DEFAULT_OPTIONS ((oc_options_t){.audio = {44100, 16}})

static inline bool oc_options_valid(oc_options_t options) {
  return options.audio.rate >= 11050 && (options.audio.bits == 8 || options.audio.bits == 16);
}

size_t oc_state_size(void);

// Zero-initialize storage before its first load. Dispose it before freeing.
void oc_dispose(void*);
oc_nes_t *oc_load(void*, const uint8_t*, size_t);
oc_nes_t *oc_load_with_options(void*, const uint8_t*, size_t, oc_options_t);
bool oc_frame_valid(const oc_nes_t*);

oc_context_t *oc_context(oc_nes_t*);
typedef void (*oc_nes_fn)(oc_context_t*, oc_arena_t*, oc_nes_t*);
bool oc_execute(oc_nes_t*, oc_nes_fn);

#endif
