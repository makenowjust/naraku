#ifndef OPTCARROT_DRIVERS_H
#define OPTCARROT_DRIVERS_H

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>

static inline _Noreturn void driver_invalid_audio(void) { abort(); }

// The host owns the current FPS reading and the attached devices.
typedef struct driver_fps driver_fps_t;
typedef struct driver_port driver_port_t;

struct driver_port {
  void (*input)(driver_port_t *, uint64_t);
  driver_fps_t *(*video)(driver_port_t *);
  void (*audio)(driver_port_t *);
};

struct driver_fps {
  void (*record)(driver_fps_t *);
};

/** @kikyo nullable: port */
static inline void driver_input(driver_port_t *port, uint64_t frame) {
  if (port) port->input(port, frame);
}
/** @kikyo nullable: port */
static inline driver_fps_t *driver_video(driver_port_t *port) {
  return port ? port->video(port) : NULL;
}
/** @kikyo nullable: fps */
static inline void driver_record(driver_fps_t *fps) {
  if (fps) fps->record(fps);
}
/** @kikyo nullable: port */
static inline void driver_audio(driver_port_t *port) {
  if (port) port->audio(port);
}
#endif
