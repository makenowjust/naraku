// Headless iNES NROM runner. No Ruby headers or runtime are needed.
#define _POSIX_C_SOURCE 200809L
#include "core.h"
#include <stdio.h>
#include <time.h>

enum { frames = 180 };

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec * 1e-9;
}

static bool trace_frame(oc_nes_t* nes) {
  oc_buffer_t *video = nes->ppu->output_pixels, *audio = nes->apu->output;
  oc_cpu_t* cpu = nes->cpu;
  uint64_t clocks[] = {cpu->clk, cpu->clk_total, cpu->clk_frame, cpu->_pc};
  return fwrite(clocks, sizeof clocks, 1, stdout) == 1 &&
         fwrite(video->items->items, sizeof(int32_t), video->count, stdout) == video->count &&
         fwrite(audio->items->items, sizeof(int32_t), audio->count, stdout) == audio->count &&
         fwrite(cpu->ram->items, sizeof(uint32_t), cpu->ram->len, stdout) == cpu->ram->len;
}

int main(int argc, char** argv) {
  if (argc != 3 || (strcmp(argv[1], "--benchmark") && strcmp(argv[1], "--trace"))) {
    fprintf(stderr, "usage: %s --benchmark|--trace ROM.nes\n", argv[0]);
    return 1;
  }
  bool trace = !strcmp(argv[1], "--trace");
  FILE* file = fopen(argv[2], "rb");
  if (!file) {
    perror(argv[2]);
    return 1;
  }
  oc_init_tiles();
  void* state = malloc(oc_state_size());
  uint8_t image[16 + 32768 + 8192];
  size_t length = fread(image, 1, sizeof image, file);
  oc_nes_t* nes = state ? oc_load(state, image, length) : NULL;
  fclose(file);
  if (!nes) {
    free(state);
    fprintf(stderr, "Expected a complete NTSC iNES NROM image without trainer or battery\n");
    return 1;
  }
  oc_buffer_t* video = nes->ppu->output_pixels;
  double start = 0;
  for (int i = 0; i < frames; i++) {
    oc_nes_step(nes);
    if (!oc_frame_valid(nes)) {
      fprintf(stderr, "Unexpected output at frame %d\n", i + 1);
      free(state);
      return 1;
    }
    if (trace && !trace_frame(nes)) {
      free(state);
      return 1;
    }
    if (i == frames - 10) start = now();
  }
  if (trace) {
    free(state);
    return fflush(stdout) != 0;
  }
  double fps = 9 / (now() - start);
  uint16_t sum = 0;
  for (size_t i = 0; i < video->count; i++) sum += (uint8_t)video->items->items[i];
  free(state);
  printf("fps: %.2f\nchecksum: %u\n", fps, (unsigned)sum);
  return 0;
}
