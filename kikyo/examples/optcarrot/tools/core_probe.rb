# frozen_string_literal: true

require 'tmpdir'

# Test-only access to internal registers. Replay the short CPU programs
# directly against core.o without exposing mutable device state to Ruby.
class CoreProbe
  BUILD = File.expand_path('../../../../build/kikyo-optcarrot', __dir__)
  CPU = %w[_pc _a _x _y _p_nz _p_c _p_v _sp _p_i _p_d opcode addr data clk_target clk_nmi clk_irq clk jammed irq_flags].freeze
  APU = %w[frame_counter rate_counter dmc_clock frame_irq_clock frame_divider frame_irq_repeat
           dmc.dma_address dmc.dma_buffered dmc.dma_length_counter dmc.cur_sample dmc.out_shifter dmc.out_active
           pulse_0.wave_length pulse_1.wave_length pulse_0.sweep_count pulse_1.sweep_count
           triangle.linear_counter noise.bits mixer.acc mixer.prev mixer.next].freeze

  PPU = %w[io_latch io_buffer scroll_latch scroll_toggle scroll_xfine regs_oam need_nmi vblank vblanking
           sp_addr sp_index sp_latch sp_overflow sp_buffered sp_zero_in_line bg_enabled sp_enabled sp_active
           scroll_addr_0_4 scroll_addr_5_14 name_io_addr io_addr io_pattern bg_pattern].freeze

  def self.open(rom)
    Dir.mktmpdir do |dir|
      source = File.join(dir, 'probe.c')
      exe = File.join(dir, 'probe')
      File.write(source, program)
      system(ENV.fetch('CC', 'cc'), "-I#{BUILD}", source, File.join(BUILD, 'core.o'), '-o', exe, exception: true)
      IO.popen([exe, rom], 'r+b') { |io| yield new(io) }
    end
  end

  def initialize(io)
    @io = io
  end

  def fields(object, names)
    names.map do |name|
      value = name.split('.').reduce(object) { |obj, key| obj.instance_variable_get("@#{key}") }
      # Optional u32 uses UINT64_MAX, read as -1 in the signed trace.
      next -1 if name == 'opcode' && value.nil?

      value == true ? 1 : value || 0
    end
  end

  def run(nes, dma: false)
    cpu = nes.cpu
    pads = nes.instance_variable_get(:@pads).instance_variable_get(:@pads)
    state = fields(cpu, CPU) + [cpu.next_frame_clock, dma ? 1 : 0, nes.ppu.instance_variable_get(:@regs_oam), *pads.map(&:buttons)]
    @io.write('C', state.pack('q*'), cpu.ram.pack('C*'))
    cpu.run
    expected = fields(cpu, CPU) + fields(nes.apu, APU) + pads.map { it.instance_variable_get(:@stream) }
    expected << nes.ppu.instance_variable_get(:@nmt_ref).first[0]
    yield expected, @io.read(expected.size * 8).unpack('q*')
    yield cpu.ram.pack('C*'), @io.read(2048)
    yield nes.ppu.instance_variable_get(:@sp_ram).pack('C*'), @io.read(256)
    samples = nes.apu.instance_variable_get(:@buffer)
    yield samples, @io.read(@io.read(4).unpack1('L') * 4).unpack('l*')
  end

  def frame(nes, reset: false)
    @io.write(reset ? 'R' : 'F')
    expected = fields(nes.cpu, CPU) + fields(nes.apu, APU) + fields(nes.ppu, PPU)
    expected << (nes.ppu.instance_variable_get(:@sp_phase) || -1)
    yield expected, @io.read(expected.size * 8).unpack('q*')
    %i[@bg_pixels @sp_buffer].each do |key|
      bytes = nes.ppu.instance_variable_get(key).pack('C*')
      yield bytes, @io.read(bytes.size)
    end
  end

  def background(mode, page, bytes)
    @io.write('B', [mode == :vertical ? 1 : 0, page].pack('CC'), bytes.pack('C*'))
    [@io.read(65_536 * 2), @io.read(32_768 * 3 * 2)]
  end

  def memory
    @io.write('D')
    @io.read(2048 + 32_768 + 8192)
  end

  def bus_cache_sizes
    @io.write('H')
    @io.read(8).unpack('L*')
  end

  def bus_tags
    @io.write('T')
    %i[fetch store].to_h { [it, @io.read(65_537 * 4).unpack('L*')] }
  end

  def samples
    @io.write('M')
    @io.read(512 * 4).unpack('l*')
  end

  def self.pulse_cases
    4.times.map do |n|
      <<~C
        case OC_CPU_WRITE_HANDLER_OPTCARROT_APU_PULSE_POKE_#{n}: {
          oc_apu_pulse_t *p = h.as.optcarrot_apu_pulse_poke_#{n};
          if (p == nes->apu->pulse_1) tags[i] |= 0x10000;
          else if (p != nes->apu->pulse_0) return 1;
          break;
        }
      C
    end.join
  end

  def self.program
    <<~C
      #include "core.h"
      #include <stdio.h>
      static void sample(oc_apu_t *apu) {
        apu->dmc->cur_sample = 0x7000;
        for (int active = 1; active >= 0; --active) {
          #{%w[pulse_0 pulse_1 triangle noise].each_with_index.map do |channel, i|
            c = "apu->#{channel}"
            "#{c}->active = active; #{c}->timer = #{i * 12}; #{c}->freq = #{23 + (i * 7)}; #{c}->rate = 73;" \
              "#{" #{c}->envelope->output = #{256 * (i + 1)};" unless channel == 'triangle'}"
          end.join("\n")}
          for (int wave = 0; wave < 4; ++wave) {
            apu->pulse_0->form = OC_APU_PULSE_WAVE_FORM->items[wave];
            for (int mode = 0; mode < 2; ++mode) {
              apu->noise->shifter = mode ? OC_APU_NOISE_NEXT_BITS_6 : OC_APU_NOISE_NEXT_BITS_1;
              for (int i = 0; i < 32; ++i) {
                int32_t s = oc_apu_mixer_sample(apu->mixer);
                fwrite(&s, sizeof(s), 1, stdout);
              }
            }
          }
        }
      }
      static void background(oc_ppu_t *ppu, int page) {
        for (int i = 0; i < 1024; ++i) {
          unsigned addr = 0x2000 + page * 1024 + i;
          ppu->scroll_addr_0_4 = addr & 31;
          ppu->scroll_addr_5_14 = addr & ~31u;
          oc_ppu_poke_2007(ppu, 0x2007, getchar());
        }
        fwrite(ppu->name_lut->items, sizeof(uint16_t), 65536, stdout);
        for (int i = 0; i < 32768; ++i) {
          oc_ppu_attribute_t *row = ppu->attr_lut->items[i];
          uint16_t palette = 0;
          while (palette < 4 && row->tiles != OC_PPU_TILE_LUT->items[palette]) ++palette;
          uint16_t tuple[] = {row->address, palette, row->shift};
          fwrite(tuple, sizeof tuple, 1, stdout);
        }
      }
      int main(int argc, char **argv) {
        FILE *file = fopen(argv[1], "rb");
        uint8_t image[40976];
        size_t size = fread(image, 1, sizeof image, file);
        fclose(file);
        void *state = calloc(1, oc_state_size());
        oc_nes_t *nes = oc_load(state, image, size);
        int op;
        while ((op = getchar()) != EOF) {
          if (op == 'B') {
            uint8_t flags = image[6];
            image[6] = (flags & ~1) | getchar();
            nes = oc_load(state, image, size);
            image[6] = flags;
            background(nes->ppu, getchar());
            fflush(stdout);
            continue;
          }
          if (op != 'F') nes = oc_load(state, image, size);
          oc_cpu_t *cpu = nes->cpu;
          if (cpu->apu != nes->apu || cpu->ppu != nes->ppu ||
              nes->apu->cpu != cpu || nes->ppu->cpu != cpu ||
              nes->pads->cpu != cpu || nes->pads->apu != nes->apu || nes->rom->cpu != cpu) return 2;
          if (op == 'D') {
            for (int i = 0; i < 2048; ++i) putchar(oc_cpu_fetch(cpu, i));
            for (int i = 32768; i < 65536; ++i) putchar(oc_cpu_fetch(cpu, i));
            for (int i = 0; i < 2048; ++i) oc_cpu_store(cpu, i, (i * 31) & 255);
            for (int i = 0; i < 8192; ++i) putchar(oc_cpu_fetch(cpu, i));
          } else if (op == 'H') {
            uint32_t counts[] = { cpu->peeks.len, cpu->pokes.len };
            fwrite(counts, sizeof counts, 1, stdout);
          } else if (op == 'T') {
            uint32_t tags[65537];
            for (int i = 0; i <= 65536; ++i) tags[i] = oc_cpu_read_handler_u8_indexed_array_get(cpu->fetch, i).tag;
            fwrite(tags, sizeof tags, 1, stdout);
            for (int i = 0; i <= 65536; ++i) {
              oc_cpu_write_handler_t h = oc_cpu_write_handler_u8_indexed_array_get(cpu->store, i);
              tags[i] = h.tag;
              // Both pulse receivers use the same method tags.
              switch (h.tag) {
                #{pulse_cases}
                default: break;
              }
            }
            fwrite(tags, sizeof tags, 1, stdout);
          } else if (op == 'F' || op == 'R') {
            if (op == 'F') oc_nes_step(nes);
            int64_t frame[] = {
              #{CPU.map { "cpu->#{it}" }.join(', ')},
              #{APU.map { "nes->apu->#{it.gsub('.', '->')}" }.join(', ')},
              #{PPU.map { "nes->ppu->#{it}" }.join(', ')},
              (int64_t)nes->ppu->sp_phase
            };
            fwrite(frame, sizeof frame, 1, stdout);
            for (int i = 0; i < 16; ++i) putchar(nes->ppu->bg_pixels->items[i]);
            for (int i = 0; i < 128; ++i) putchar(nes->ppu->sp_buffer->items[i]);
          } else if (op == 'M') {
            sample(nes->apu);
          } else {
            int64_t in[#{CPU.size + 5}];
            if (fread(in, sizeof in, 1, stdin) != 1) return 1;
            int64_t *args = in + #{CPU.size};
            if (args[1]) oc_ppu_setup_frame(nes->ppu);
            nes->ppu->regs_oam = args[2];
            for (int i = 0; i < 2; i++) nes->pads->pads.items[i]->buttons = args[3+i];
            #{CPU.each_with_index.map { |name, i| "cpu->#{name} = in[#{i}];" }.join("\n")}
            cpu->clk_frame = args[0];
            for (int i = 0; i < 2048; i++) cpu->ram->items[i] = getchar();
            oc_cpu_run(cpu);
            int64_t out[] = {
              #{CPU.map { "cpu->#{it}" }.join(', ')},
              #{APU.map { "nes->apu->#{it.gsub('.', '->')}" }.join(', ')},
              nes->pads->pads.items[0]->stream, nes->pads->pads.items[1]->stream,
              nes->ppu->nmt_ref.items[0]->items[0]
            };
            fwrite(out, sizeof out, 1, stdout);
            for (int i = 0; i < 2048; i++) putchar(cpu->ram->items[i]);
            for (int i = 0; i < 256; i++) putchar(nes->ppu->sp_ram->items[i]);
            oc_i32_bounded_array_t *buffer = nes->apu->buffer;
            uint32_t count = (uint32_t)buffer->len;
            fwrite(&count, sizeof count, 1, stdout);
            fwrite(buffer->items, sizeof(int32_t), buffer->len, stdout);
          }
          fflush(stdout);
        }
        oc_dispose(state);
        free(state);
        return 0;
      }
    C
  end
end
