// Headless iNES NROM runner. No Ruby headers or runtime are needed.
#define _POSIX_C_SOURCE 200809L
#include "core.h"
#include <stdio.h>
#include <time.h>

enum { frames = 180 };

static oc_nes_t* load_rom(FILE* file) {
  uint8_t h[16];
  if (
    fread(h, 1, sizeof h, file) != sizeof h || memcmp(h, "NES\032", 4) || (h[4] != 1 && h[4] != 2) || h[5] > 1 ||
    (h[6] & ~1) || h[7] || h[9]
  )
    return NULL;
  oc_nes_t* nes = oc_machine(h[6] & 1);
  uint8_t* prg = nes->cpu->prg->items;
  size_t len = h[4] * 16384;
  if (fread(prg, 1, len, file) != len) return NULL;
  if (h[4] == 1) memcpy(prg + len, prg, len);

  oc_ppu_t* ppu = nes->ppu;
  ppu->chr_mem_writable = !h[5];
  if (h[5]) {
    for (size_t i = 0; i < ppu->chr_mem->len; i++) {
      int byte = fgetc(file);
      if (byte == EOF) return NULL;
      ppu->chr_mem->items[i] = byte;
    }
  }
  return nes;
}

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
  oc_nes_t* nes = load_rom(file);
  fclose(file);
  if (!nes) {
    fprintf(stderr, "Expected a complete NTSC iNES NROM image without trainer or battery\n");
    return 1;
  }
  oc_cpu_boot(nes->cpu);
  oc_buffer_t* video = nes->ppu->output_pixels;
  double start = 0;
  for (int i = 0; i < frames; i++) {
    oc_nes_step(nes);
    if (
      video->invalid || nes->apu->output->invalid || nes->apu->buffer->invalid || video->count != 256 * 240 ||
      nes->apu->output->count != 735
    ) {
      fprintf(stderr, "Unexpected output at frame %d\n", i + 1);
      return 1;
    }
    if (trace && !trace_frame(nes)) return 1;
    if (i == frames - 10) start = now();
  }
  if (trace) return fflush(stdout) != 0;
  double fps = 9 / (now() - start);
  uint16_t sum = 0;
  for (size_t i = 0; i < video->count; i++) sum += (uint8_t)video->items->items[i];
  printf("fps: %.2f\nchecksum: %u\n", fps, (unsigned)sum);
  return 0;
}
