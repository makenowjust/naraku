// Headless iNES runner. No Ruby headers or runtime are needed.
#define _POSIX_C_SOURCE 200809L
#include "optcarrot.h"
#include <errno.h>
#include <getopt.h>
#include <stdio.h>
#include <time.h>

enum { frames = 180 };

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec * 1e-9;
}

static bool trace_frame(oc_nes_t* nes) {
  oc_i32_array_t *video = &nes->ppu->output_pixels, *audio = &nes->apu->output;
  oc_cpu_t* cpu = nes->cpu;
  uint64_t clocks[] = {cpu->clk, cpu->clk_total, cpu->clk_frame, cpu->_pc};
  return fwrite(clocks, sizeof clocks, 1, stdout) == 1 &&
         fwrite(video->items, sizeof(int32_t), video->len, stdout) == video->len &&
         fwrite(audio->items, sizeof(int32_t), audio->len, stdout) == audio->len &&
         fwrite(cpu->ram->items, sizeof(uint32_t), cpu->ram->len, stdout) == cpu->ram->len;
}

static void release_state(void* state) {
  oc_dispose(state);
  free(state);
}

static bool parse_uint(const char* text, uint32_t* result) {
  if (*text < '0' || *text > '9') return false;
  char* end;
  errno = 0;
  unsigned long value = strtoul(text, &end, 10);
  if (errno || *end || value > UINT32_MAX) return false;
  *result = (uint32_t)value;
  return true;
}

int main(int argc, char** argv) {
  static const struct option flags[] = {
    {"benchmark", no_argument, NULL, 'b'},
    {"trace", no_argument, NULL, 't'},
    {"sprite-limit", no_argument, NULL, 's'},
    {"no-sprite-limit", no_argument, NULL, 'n'},
    {"audio-sample-rate", required_argument, NULL, 'r'},
    {"audio-bit-depth", required_argument, NULL, 'd'},
    {0}
  };
  oc_options_t options = OC_DEFAULT_OPTIONS;
  int mode = 0, flag;
  while ((flag = getopt_long(argc, argv, "", flags, NULL)) != -1) {
    switch (flag) {
      case 'b': case 't':
        if (mode) goto usage;
        mode = flag;
        break;
      case 's': case 'n': options.sprite_limit = flag == 's'; break;
      case 'r':
        if (!parse_uint(optarg, &options.audio.rate)) goto usage;
        break;
      case 'd':
        if (!parse_uint(optarg, &options.audio.bits)) goto usage;
        break;
      default: goto usage;
    }
  }
  if (!mode || optind != argc - 1 || !oc_options_valid(options)) goto usage;
  bool trace = mode == 't';
  FILE* file = fopen(argv[optind], "rb");
  if (!file) {
    perror(argv[optind]);
    return 1;
  }
  void* state = calloc(1, oc_state_size());
  static uint8_t image[OC_MAX_IMAGE_SIZE];
  size_t length = fread(image, 1, sizeof image, file);
  oc_nes_t* nes = state ? oc_load_with_options(state, image, length, options) : NULL;
  fclose(file);
  if (!nes) {
    release_state(state);
    fprintf(stderr, "Expected a complete NTSC iNES image without trainer or battery\n");
    return 1;
  }
  oc_i32_array_t* video = &nes->ppu->output_pixels;
  double start = 0;
  for (int i = 0; i < frames; i++) {
    if (!oc_execute(nes, oc_nes_step) || !oc_frame_valid(nes)) {
      fprintf(stderr, "Unexpected output at frame %d\n", i + 1);
      release_state(state);
      return 1;
    }
    if (trace && !trace_frame(nes)) {
      release_state(state);
      return 1;
    }
    if (i == frames - 10) start = now();
  }
  if (trace) {
    release_state(state);
    return fflush(stdout) != 0;
  }
  double fps = 9 / (now() - start);
  uint16_t sum = 0;
  for (size_t i = 0; i < video->len; i++) sum += (uint8_t)video->items[i];
  release_state(state);
  printf("fps: %.2f\nchecksum: %u\n", fps, (unsigned)sum);
  return 0;

usage:
  fprintf(stderr, "usage: %s --benchmark|--trace [--[no-]sprite-limit] "
                  "[--audio-sample-rate HZ] [--audio-bit-depth 8|16] ROM.nes\n", argv[0]);
  return 1;
}
