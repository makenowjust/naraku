#ifndef OPTCARROT_DRIVERS_H
#define OPTCARROT_DRIVERS_H

typedef struct driver_port driver_port_t;
struct driver_port {
  void (*input)(driver_port_t *, uint64_t);
  double (*video)(driver_port_t *, oc_i32_array_t *);
  void (*dispose)(driver_port_t *, oc_nes_t *);
  void (*audio)(driver_port_t *, oc_i32_array_t *);
};

struct oc_config_t {
  oc_drivers_t drivers;
  oc_context_t* context;
  oc_arena_t* arena;
  const uint8_t* image;
  uint32_t frames;
  bool print_fps_history;
  bool print_p95fps;
};
struct oc_input_t { driver_port_t* port; };
struct oc_video_t {
  oc_i32_array_t* palette;
  driver_port_t* port;
};
struct oc_audio_t {
  oc_audio_spec_t spec;
  driver_port_t* port;
};
oc_config_t *oc_configure(oc_context_t *, oc_arena_t *, const uint8_t *);
#endif
