#include <time.h>
#include "values.h"
#include "core.h"
#include "cartridge.h"

static oc_nes_t load_nes(VALUE self) {
  return (oc_nes_t){.device = box(self)};
}
// C99 compound literals live until the enclosing wrapper returns.
#define COUNTER &(oc_apu_length_counter_t){0}
#define PULSE_STATE \
  &(oc_apu_pulse_t){.form = &(oc_integer_table_t){0}, .length_counter = COUNTER, .envelope = &(oc_apu_envelope_t){0}}
#define MIXER_STATE                                                                                              \
  (oc_apu_mixer_t) {                                                                                             \
    .pulse_0 = PULSE_STATE, .pulse_1 = PULSE_STATE, .triangle = &(oc_apu_triangle_t){.length_counter = COUNTER}, \
    .noise = &(                                                                                                  \
      oc_apu_noise_t                                                                                             \
    ){.shifter = &(oc_integer_table_t){0}, .length_counter = COUNTER, .envelope = &(oc_apu_envelope_t){0}},      \
    .dmc = &(oc_apu_dmc_t){0}                                                                                    \
  }

static oc_apu_t
apu_state(VALUE self, oc_apu_mixer_t* mixer, oc_cpu_t* cpu, oc_integer_table_t* clocks, oc_apu_samples_t* samples) {
  return (oc_apu_t){
    .device = box(self),
    .cpu = cpu,
    .oscillator_clocks = clocks,
    .buffer = samples,
    .output = samples + 1,
    .mixer = mixer,
    .pulse_0 = mixer->pulse_0,
    .pulse_1 = mixer->pulse_1,
    .triangle = mixer->triangle,
    .noise = mixer->noise,
    .dmc = mixer->dmc
  };
}
#define APU_STATE(self, cpu) apu_state((self), &MIXER_STATE, cpu, &(oc_integer_table_t){0}, (oc_apu_samples_t[2]){0})

static oc_cpu_t load_cpu(VALUE self) {
  host_value_t device = box(self);
  return (oc_cpu_t){.device = device, .clk = host_clk(device), .clk_frame = host_clk_frame(device)};
}

static oc_apu_t restore_apu(oc_apu_t apu) {
  *apu.cpu = load_cpu(unbox(host_cpu(apu.device)));
  oc_apu_restore_clock(&apu);
  return apu;
}
#define load_apu(self) restore_apu(APU_STATE(self, &(oc_cpu_t){0}))

#include "bindings.h"

static VALUE nes_initialize(int argc, VALUE* argv, VALUE self) {
  rb_check_arity(argc, 0, 1);
  oc_nes_t nes = load_nes(self);
  host_value_t options = box(argc ? argv[0] : rb_argv);
  oc_nes_init(&nes, &options);
  return Qnil;
}

static VALUE nes_reset(VALUE self) {
  oc_nes_t nes = load_nes(self);
  oc_device_t cpu = {host_cpu(nes.device)}, apu = {host_apu(nes.device)}, ppu = {host_ppu(nes.device)};
  oc_device_t rom = {host_rom(nes.device)}, pads = {host_pads(nes.device)};
  nes.cpu = &cpu;
  nes.apu = &apu;
  nes.ppu = &ppu;
  nes.rom = &rom;
  nes.pads = &pads;
  oc_nes_reset(&nes);
  rb_ivar_set(unbox(cpu.handle), rb_intern("kikyo_pads"), unbox(host_pads(pads.handle)));
  install_cartridge(unbox(cpu.handle), unbox(ppu.handle), unbox(rom.handle));
  return Qnil;
}
// The default headless audio and input ticks are empty. Keep the upstream
// monotonic timing window, including its zero first sample. Custom drivers
// (including per-instance overrides) still receive their normal events.
VALUE deliver_frame(VALUE self) {
  host_value_t nes = box(self);
  VALUE input = unbox(host_input(nes)), video = unbox(host_video(nes)), audio = unbox(host_audio(nes));
  if (CLASS_OF(input) != rb_path2class("Optcarrot::Input"))
    rb_funcall(input, rb_intern("tick"), 2, ULL2NUM(host_frame(nes)), unbox(host_pads(nes)));
  VALUE fps;
  if (CLASS_OF(video) == rb_path2class("Optcarrot::Video")) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now)) rb_sys_fail("clock_gettime");
    double timestamp = (double)now.tv_sec + (double)now.tv_nsec / 1e9;
    VALUE times = rb_ivar_get(video, rb_intern("@times"));
    rb_ary_push(times, DBL2NUM(timestamp));
    if (RARRAY_LEN(times) > 10) rb_ary_shift(times);
    long n = RARRAY_LEN(times);
    fps = n < 2 ? INT2FIX(0) : DBL2NUM(1.0 / ((timestamp - NUM2DBL(rb_ary_entry(times, 0))) / (n - 1)));
  } else {
    fps = rb_funcall(video, rb_intern("tick"), 1, unbox(host_output_pixels(host_ppu(nes))));
  }
  host_set_fps(nes, box(fps));
  if (host_history(nes)) rb_ary_push(unbox(host_fps_history(nes)), fps);
  if (CLASS_OF(audio) != rb_path2class("Optcarrot::Audio"))
    rb_funcall(audio, rb_intern("tick"), 1, unbox(host_output(host_apu(nes))));
  return fps;
}

static VALUE nes_step(VALUE self) {
  return c_nes_step(self, self);
}
static VALUE run_frames(VALUE self) {
  return c_nes_run(self, self);
}
static VALUE dispose(VALUE self) {
  return rb_funcall(self, rb_intern("dispose"), 0);
}

static VALUE nes_run(VALUE self) {
  VALUE config = rb_ivar_get(self, rb_intern("@conf"));
  if (RTEST(rb_funcall(config, rb_intern("stackprof_mode"), 0))) return rb_call_super(0, NULL);
  return rb_ensure(run_frames, self, dispose, self);
}

static VALUE peek_nop(VALUE self, VALUE addr) {
  return c_cpu_peek_nop(self, self, addr);
}
static VALUE peek_jam_2(VALUE self, VALUE addr) {
  return c_cpu_peek_jam_2(self, self, addr);
}
static VALUE current_clock(VALUE self) {
  return c_cpu_current_clock(self, self);
}
static VALUE next_frame_clock(VALUE self) {
  return c_cpu_next_frame_clock(self, self);
}

void finish_ppu(host_value_t device) {
  oc_pixels_t pixels = {host_output_pixels(device)}, palette = {host_colors(device)};
  oc_ppu_t ppu = {
    .device = device,
    .frame_end = true,
    .hclk_target = host_hclk_target(device),
    .output_pixels = &pixels,
    .palette = &palette
  };
  oc_ppu_vsync(&ppu);
}

void finish_cpu(host_value_t device) {
  oc_cpu_t cpu = load_cpu(unbox(device));
  oc_device_t ppu = {host_ppu(device)};
  cpu.ppu = &ppu;
  cpu.ppu_sync = host_ppu_sync(device);
  cpu.clk_total = host_clk_total(device);
  cpu.clk_nmi = host_clk_nmi(device);
  cpu.clk_irq = host_clk_irq(device);
  oc_cpu_vsync(&cpu);
  host_set_clk(device, cpu.clk);
  host_set_clk_total(device, cpu.clk_total);
  host_set_clk_nmi(device, cpu.clk_nmi);
  host_set_clk_irq(device, (uint32_t)cpu.clk_irq);
}

void setup_frame(host_value_t processor, host_value_t device) {
  oc_cpu_t cpu = {.clk_target = host_clk_target(processor)};
  oc_pixels_t pixels = {host_output_pixels(device)};
  oc_ppu_t ppu =
    {.cpu = &cpu, .output_pixels = &pixels, .odd_frame = host_odd_frame(device), .hclk = host_hclk(device)};
  oc_ppu_setup_frame(&ppu);
  host_set_odd_frame(device, ppu.odd_frame);
  host_set_vclk(device, ppu.vclk);
  host_set_hclk_target(device, ppu.hclk_target);
  host_set_clk_frame(processor, cpu.clk_frame);
  host_set_clk_target(processor, cpu.clk_target);
}

// The same name table may appear in multiple PPU banks. Keep aliases
// when copying a snapshot so mirrored reads observe CPU writes immediately.
typedef struct {
  uint32_t data[4][1024];
  oc_u32_array_t banks[4];
  oc_u32_array_t* refs[4];
  oc_u32_array_array_t array;
} name_tables_t;

static void bind_name_tables(oc_ppu_t* ppu, name_tables_t* tables) {
  VALUE banks = unbox(host_nmt_ref(ppu->device));
  for (int i = 0; i < 4; i++) {
    VALUE bank = rb_ary_entry(banks, i);
    int j = 0;
    while (j < i && rb_ary_entry(banks, j) != bank) ++j;
    if (j == i) {
      read_bytes(tables->data[i], bank, 1024);
      tables->banks[i] = (oc_u32_array_t){tables->data[i], 1024, 1024};
    }
    tables->refs[i] = &tables->banks[j];
  }
  tables->array = (oc_u32_array_array_t){tables->refs, 4, 4};
  ppu->nmt_ref = &tables->array;
}

VALUE cpu_run(VALUE self) {
  oc_cpu_t cpu = load_cpu(self);
  oc_apu_t apu = APU_STATE(unbox(host_apu(cpu.device)), &cpu);
  apu.pulse_0->apu = apu.pulse_1->apu = apu.triangle->apu = apu.noise->apu = apu.dmc->apu = &apu;
  apu.dmc->cpu = &cpu;
  cpu.apu = &apu;
  uint8_t pixels[16];
  oc_u8_array_t background = {pixels, 16, 16};
  cpu.screen = &(oc_ppu_t){.device = host_ppu(cpu.device), .cpu = &cpu, .bg_pixels = &background};
  VALUE pads = rb_ivar_get(self, rb_intern("kikyo_pads"));
  oc_pad_t* items[] = {&(oc_pad_t){0}, &(oc_pad_t){0}};
  cpu.pads = &(oc_pads_t){.cpu = &cpu, .pads = &(oc_pad_array_t){items, 2, 2}};
  VALUE holder = rb_ivar_get(self, rb_intern("kikyo_cartridge"));
  cartridge_t* cart = cartridge(holder);
  uint32_t oam[256];
  oc_u32_array_t sprites = {oam, 256, 256};
  name_tables_t names;
  oc_integer_table_t palette_ram;
  oc_device_t monitor;
  oc_pixels_t palette = {0}, output_color = {0};
  if (cart) {
    host_value_t device = cpu.screen->device;
    bind_name_tables(cpu.screen, &names);
    monitor.handle = host_a12_monitor(device);
    if (RTEST(unbox(monitor.handle))) cpu.screen->a12_monitor = &monitor;
    palette_ram.handle = host_palette_ram(device);
    palette.handle = host_colors(device);
    output_color.handle = host_output_color(device);
    cpu.screen->palette_ram = &palette_ram;
    cpu.screen->palette = &palette;
    cpu.screen->output_color = &output_color;
    if (cart->chr_ram) read_bytes(cart->chr, unbox(host_chr_mem(device)), 8192);
    cpu.screen->chr_mem = &cart->patterns;
    if (host_regs_oam(cpu.screen->device) > 255) rb_raise(rb_eRangeError, "invalid OAM address");
    read_bytes(oam, unbox(host_sp_ram(cpu.screen->device)), 256);
    cpu.screen->sp_ram = &sprites;
    for (int i = 0; i < 2; ++i) {
      host_value_t pad = box(rb_ary_entry(pads, i));
      items[i]->buttons = host_buttons(pad);
      items[i]->stream = host_stream(pad);
      items[i]->strobe = host_strobe(pad);
    }
    cpu.nrom = true;
    cpu.prg = &cart->program;
  }
  uint32_t bytes[2048];
  VALUE ram = unbox(host_ram(cpu.device));
  read_bytes(bytes, ram, 2048);
  cpu.ram = &(oc_u32_array_t){bytes, 2048, 2048};
  oc_cpu_run(&cpu);
  if (cart) {
    for (int i = 0; i < 2; ++i) {
      host_value_t pad = box(rb_ary_entry(pads, i));
      host_set_stream(pad, items[i]->stream);
      host_set_strobe(pad, items[i]->strobe);
    }
  }
  for (int i = 0; i < 2048; i++) {
    VALUE value = UINT2NUM(bytes[i]);
    if (value != rb_ary_entry(ram, i)) rb_ary_store(ram, i, value);
  }
  RB_GC_GUARD(holder);
  return Qnil;
}

// A tile is a tuple of eight byte indices. Keep the upstream table in
// contiguous native storage so the renderer can copy one row at a time.
static oc_ppu_tile_array_t palettes[4];
static oc_ppu_tile_array_t* tables[4];
static oc_ppu_tile_array_array_t tiles = {tables, 4, 4};

oc_ppu_tile_array_array_t* const OC_PPU_TILE_LUT = &tiles;

static oc_u8_array_t* positions[2];
oc_u8_array_array_t* const OC_PPU_SP_PIXEL_POSITIONS = &(oc_u8_array_array_t){positions, 2, 2};

static void load_tiles(void) {
  static uint8_t bytes_by_flip[2][8];
  static oc_u8_array_t orders[2];
  VALUE order = rb_const_get(rb_path2class("Optcarrot::PPU"), rb_intern("SP_PIXEL_POSITIONS"));
  for (int i = 0; i < 2; ++i) {
    VALUE row = rb_hash_aref(order, INT2FIX(i));
    for (int j = 0; j < 8; ++j) {
      uint32_t pos = checked_byte(rb_ary_entry(row, j));
      if (pos >= 8) rb_raise(rb_eRangeError, "invalid sprite pixel position");
      bytes_by_flip[i][j] = (uint8_t)pos;
    }
    orders[i] = (oc_u8_array_t){bytes_by_flip[i], 8, 8};
    positions[i] = &orders[i];
  }
  _Static_assert(sizeof(oc_ppu_tile_t) == 8, "unexpected tile padding");
  static oc_ppu_tile_t rows[4][65536];
  VALUE lut = rb_const_get(rb_path2class("Optcarrot::PPU"), rb_intern("TILE_LUT"));
  for (int i = 0; i < 4; i++) {
    VALUE patterns = rb_ary_entry(lut, i);
    for (int j = 0; j < 65536; j++) {
      VALUE row = rb_ary_entry(patterns, j);
      uint8_t* bytes = (uint8_t*)&rows[i][j];
      for (int k = 0; k < 8; k++) bytes[k] = checked_byte(rb_ary_entry(row, k));
    }
    palettes[i] = (oc_ppu_tile_array_t){rows[i], 65536, 65536};
    tables[i] = &palettes[i];
  }
}

// A paused scan can resume between bytes of a four-byte OAM entry.
// The first two entries start at an eight-byte aligned OAM offset.
// Later entries use their absolute index. Overflow phases wrap at 256.
static void validate_oam_cursor(const oc_ppu_t* ppu) {
  uint32_t index = ppu->sp_index;
  uint64_t phase = ppu->sp_phase;
  if (ppu->sp_addr > 255 || index > 64 || (ppu->hclk <= 64 && index != 0))
    rb_raise(rb_eRangeError, "invalid OAM cursor");
  if (phase == 0 || (phase >= 5 && phase <= 9)) return;
  bool first = phase == UINT64_MAX;
  if (first ? index == 64 : (phase < 2 || phase > 4 || index == 0)) rb_raise(rb_eRangeError, "invalid sprite phase");
  uint32_t slot = first ? index : index - 1;
  uint32_t byte = first ? 0 : (uint32_t)phase - 1;
  if (ppu->sp_addr > (slot < 2 ? 248 : 0) + 4 * slot + byte)
    rb_raise(rb_eRangeError, "OAM cursor would overrun sprite memory");
}

VALUE ppu_run(VALUE self) {
  // A PPU run ends at a CPU-visible event or the next vertical blank.
  // The palette is stable for this interval.
  host_value_t device = box(self);
  VALUE window = unbox(host_bg_pixels(device));
  uint32_t offset = host_scroll_xfine(device);
  if (offset > 8) rb_raise(rb_eRangeError, "invalid fine scroll");
  uint8_t pixels[16];
  for (int i = 0; i < 16; i++) pixels[i] = checked_byte(rb_ary_entry(window, i));
  oc_u8_array_t background = {pixels, 16, 16};
  VALUE storage = 0;
  enum { capacity = 256 * 240 };
  // During rendering the palette is stable. Queue its indices and expand
  // them at the Ruby array boundary, including for heap-owned colors.
  oc_u8_array_t codes = {ALLOCV_N(uint8_t, storage, capacity), capacity, capacity};
  oc_pixels_t sink = {.native = true, .items = &codes}, indices = {.native = true};
  oc_ppu_t ppu = {
    .device = device,
    .bg_pixels = &background,
    .output_pixels = &sink,
    .output_color = &indices,
    .scroll_xfine = offset
  };
  uint32_t chr[8192], oam[256];
  VALUE holder = rb_ivar_get(self, rb_intern("kikyo_cartridge"));
  cartridge_t* cart = cartridge(holder);
  oc_u32_array_t writable = {chr, 8192, 8192};
  if (cart && !cart->chr_ram) {
    ppu.chr_mem = &cart->patterns;
  } else {
    read_bytes(chr, unbox(host_chr_mem(device)), 8192);
    ppu.chr_mem = &writable;
  }
  read_bytes(oam, unbox(host_sp_ram(device)), 256);
  name_tables_t names;
  bind_name_tables(&ppu, &names);
  ppu.sp_ram = &(oc_u32_array_t){oam, 256, 256};
  VALUE lut = rb_const_get(rb_path2class("Optcarrot::PPU"), rb_intern("TILE_LUT"));
  VALUE current = unbox(host_bg_pattern_lut(device));
  for (int i = 0; i < 4; i++) {
    if (rb_ary_entry(lut, i) == current) ppu.bg_pattern_lut = tables[i];
  }
  if (!ppu.bg_pattern_lut || host_bg_pattern(device) > 65535) rb_raise(rb_eRangeError, "invalid tile state");
  uint32_t buffer[128] = {0};
  oc_ppu_sprite_t slots[264], *refs[264], *map[264] = {0};
  VALUE sprites = unbox(host_sp_map(device)), oam_buffer = unbox(host_sp_buffer(device));
  uint32_t limit = host_sp_limit(device), used = host_sp_buffered(device);
  if ((limit != 32 && limit != 128) || used > limit || used % 4 != 0 || host_sp_base(device) > 0x1000)
    rb_raise(rb_eRangeError, "invalid sprite state");
  read_bytes(buffer, oam_buffer, limit);
  for (int i = 0; i < 264; i++) {
    refs[i] = &slots[i];
    VALUE sprite = rb_ary_entry(sprites, i);
    if (RTEST(sprite)) {
      map[i] = refs[i];
      map[i]->behind = RTEST(rb_ary_entry(sprite, 0));
      map[i]->zero = RTEST(rb_ary_entry(sprite, 1));
      map[i]->color = (uint8_t)checked_byte(rb_ary_entry(sprite, 2));
    }
  }
  ppu.sp_buffer = &(oc_u32_array_t){buffer, limit, limit};
  ppu.sp_map = &(oc_ppu_sprite_map_t){.slots = &(oc_ppu_sprite_optional_array_t){map, 264, 264}};
  ppu.sp_map_buffer = &(oc_ppu_sprite_array_t){refs, 264, 264};
  host_value_t cpu_handle = host_cpu(device);
  oc_cpu_t cpu = load_cpu(unbox(cpu_handle));
  cpu.clk_target = host_clk_target(cpu_handle);
  cpu.clk_nmi = host_clk_nmi(cpu_handle);
  ppu.cpu = &cpu;
  oc_ppu_restore(&ppu);
  validate_oam_cursor(&ppu);
  if (ppu.sp_latch > 255) rb_raise(rb_eRangeError, "invalid sprite latch");
  oc_device_t monitor = {host_a12_monitor(device)};
  if (RTEST(unbox(monitor.handle))) {
    ppu.a12_monitor = &monitor;
    ppu.a12_state = host_a12_state(device);
  }
  // Phases 1 (nil) through 4 fill one four-byte slot. Phase 4 switches
  // to overflow scanning as soon as the last slot has been filled.
  if (used == limit && (ppu.hclk <= 64 || ppu.sp_phase == UINT64_MAX || ppu.sp_phase <= 4))
    rb_raise(rb_eRangeError, "no free sprite slot");
  oc_ppu_render(&ppu);
  oc_ppu_save(&ppu);
  if (ppu.a12_monitor) host_set_a12_state(device, ppu.a12_state);
  host_set_clk_frame(cpu_handle, cpu.clk_frame);
  host_set_clk_target(cpu_handle, cpu.clk_target);
  host_set_clk_nmi(cpu_handle, cpu.clk_nmi);
  for (uint32_t i = 0; i < limit; i++) rb_ary_store(oam_buffer, i, UINT2NUM(buffer[i]));
  if (ppu.sp_map->dirty) {
    VALUE pool = rb_ivar_get(self, rb_intern("@sp_map_buffer"));
    rb_ary_clear(sprites);
    for (int i = 0; i < 264; i++) {
      if (!map[i]) continue;
      VALUE sprite = rb_ary_entry(pool, i);
      rb_ary_store(sprite, 0, boolean(map[i]->behind));
      rb_ary_store(sprite, 1, boolean(map[i]->zero));
      rb_ary_store(sprite, 2, UINT2NUM(map[i]->color));
      rb_ary_store(sprites, i, sprite);
    }
  }
  RB_GC_GUARD(holder);
  host_set_bg_pattern_lut(device, box(rb_ary_entry(lut, ppu.bg_pattern_lut - palettes)));
  host_set_bg_pattern_lut_fetched(device, box(rb_ary_entry(lut, ppu.bg_pattern_lut_fetched - palettes)));
  if (sink.invalid) rb_raise(rb_eRangeError, "invalid PPU output");
  for (int i = 0; i < 16; i++) rb_ary_store(window, i, UINT2NUM(pixels[i]));
  uint32_t count = sink.count;
  if (count) {
    VALUE output = unbox(host_output_pixels(device)), colors = unbox(host_output_color(device));
    VALUE palette[32], line[256];
    bool immediate = true;
    for (int i = 0; i < 32; i++) {
      palette[i] = rb_ary_entry(colors, i);
      if (!RB_SPECIAL_CONST_P(palette[i])) immediate = false;
    }
    if (immediate) {
      // Headless palettes contain immediate integers, so no write barrier is needed.
      long start = RARRAY_LEN(output);
      rb_ary_resize(output, start + count);
      RARRAY_PTR_USE(output, dest, {
        for (uint32_t i = 0; i < count; i++) dest[start + i] = palette[codes.items[i]];
      });
    } else
      for (uint32_t i = 0; i < count;) {
        int n = 0;
        while (i < count && n < 256) line[n++] = palette[codes.items[i++]];
        rb_ary_cat(output, line, n);
      }
  }
  ALLOCV_END(storage);
  return Qnil;
}

static VALUE apu_proceed(VALUE self, VALUE target) {
  return c_apu_proceed(self, self, target);
}

static VALUE apu_flush_sound(VALUE self) {
  return c_apu_flush_sound(self, self);
}

VALUE apu_vsync(VALUE self) {
  return c_apu_vsync(self, self);
}

static VALUE mixer_sample(VALUE self) {
  oc_apu_mixer_t mixer = MIXER_STATE;
  host_value_t device = box(self);
  oc_apu_mixer_restore(&mixer, &device);
  int32_t sample = oc_apu_mixer_sample(&mixer);
  oc_apu_mixer_save(&mixer);
  return INT2NUM(sample);
}

// Keep the Ruby tables themselves, including their identity across register writes.
static oc_integer_table_t clocks[2], forms[4], noise[2];
static oc_integer_table_t* clock_rows[2];
static oc_integer_table_t* form_rows[4];
oc_integer_table_array_t* const OC_APU_OSCILLATOR_CLOCKS = &(oc_integer_table_array_t){clock_rows, 2, 2};
oc_integer_table_array_t* const OC_APU_PULSE_WAVE_FORM = &(oc_integer_table_array_t){form_rows, 4, 4};
oc_integer_table_t* const OC_APU_NOISE_NEXT_BITS_1 = &noise[0];
oc_integer_table_t* const OC_APU_NOISE_NEXT_BITS_6 = &noise[1];

static void load_audio_table(oc_integer_table_t* table, VALUE array) {
  Check_Type(array, T_ARRAY);
  rb_gc_register_mark_object(array);
  table->handle = box(array);
}

static void load_audio_rows(oc_integer_table_array_t* rows, oc_integer_table_t* storage, VALUE array) {
  for (size_t i = 0; i < rows->len; i++) {
    load_audio_table(&storage[i], rb_ary_entry(array, i));
    rows->items[i] = &storage[i];
  }
}

static void load_audio_tables(void) {
  VALUE apu = rb_path2class("Optcarrot::APU");
  VALUE pulse = rb_const_get(apu, rb_intern("Pulse"));
  VALUE channel = rb_const_get(apu, rb_intern("Noise"));
  load_audio_rows(OC_APU_OSCILLATOR_CLOCKS, clocks, rb_const_get(apu, rb_intern("OSCILLATOR_CLOCKS")));
  load_audio_rows(OC_APU_PULSE_WAVE_FORM, forms, rb_const_get(pulse, rb_intern("WAVE_FORM")));
  load_audio_table(OC_APU_NOISE_NEXT_BITS_1, rb_const_get(channel, rb_intern("NEXT_BITS_1")));
  load_audio_table(OC_APU_NOISE_NEXT_BITS_6, rb_const_get(channel, rb_intern("NEXT_BITS_6")));
}

RUBY_FUNC_EXPORTED void Init_optcarrot_native(void) {
  load_audio_tables();
  load_tiles();
  VALUE optcarrot = rb_path2class("Optcarrot");
#ifdef OC_PROFILE
  extern void oc_profile_init(VALUE);
  oc_profile_init(optcarrot);
#endif
  VALUE nes = rb_define_module_under(optcarrot, "NativeNES");
  rb_define_private_method(nes, "initialize", nes_initialize, -1);
  rb_define_method(nes, "reset", nes_reset, 0);
  rb_define_method(nes, "step", nes_step, 0);
  rb_define_method(nes, "run", nes_run, 0);
  rb_prepend_module(rb_path2class("Optcarrot::NES"), nes);

  VALUE cpu = rb_define_module_under(optcarrot, "NativeCPU");
  rb_define_method(cpu, "peek_nop", peek_nop, 1);
  rb_define_method(cpu, "peek_jam_2", peek_jam_2, 1);
  rb_define_method(cpu, "current_clock", current_clock, 0);
  rb_define_method(cpu, "next_frame_clock", next_frame_clock, 0);
  rb_define_method(cpu, "run", cpu_run, 0);
  rb_prepend_module(rb_path2class("Optcarrot::CPU"), cpu);

  VALUE ppu = rb_define_module_under(optcarrot, "NativePPU");
  rb_define_method(ppu, "run", ppu_run, 0);
  rb_prepend_module(rb_path2class("Optcarrot::PPU"), ppu);

  VALUE apu = rb_define_module_under(optcarrot, "NativeAPU");
  rb_define_method(apu, "proceed", apu_proceed, 1);
  rb_define_method(apu, "flush_sound", apu_flush_sound, 0);
  rb_define_method(apu, "vsync", apu_vsync, 0);
  rb_prepend_module(rb_path2class("Optcarrot::APU"), apu);

  VALUE mixer = rb_define_module_under(optcarrot, "NativeMixer");
  rb_define_method(mixer, "sample", mixer_sample, 0);
  rb_prepend_module(rb_path2class("Optcarrot::APU::Mixer"), mixer);
}
