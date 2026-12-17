# frozen_string_literal: true

require 'English'
require 'erb'
require 'fileutils'
require 'tmpdir'

# Test-only access to internal registers. Replay the short CPU programs
# directly against optcarrot.o without exposing mutable registers to Ruby.
class NativeNES
  BUILD = OptcarrotExample::STANDALONE
  CPU = %w[_pc _a _x _y _p_nz _p_c _p_v _sp _p_i _p_d opcode addr data clk_target clk_nmi clk_irq clk jammed irq_flags].freeze
  APU = %w[frame_counter rate_counter dmc_clock frame_irq_clock frame_divider frame_irq_repeat
           dmc.dma_address dmc.dma_buffered dmc.dma_length_counter dmc.cur_sample dmc.out_shifter dmc.out_active
           pulse_0.wave_length pulse_1.wave_length pulse_0.sweep_count pulse_1.sweep_count
           triangle.linear_counter noise.bits mixer.acc mixer.prev mixer.next].freeze

  PPU = %w[io_latch io_buffer scroll_latch scroll_toggle scroll_xfine regs_oam need_nmi vblank vblanking
           sp_addr sp_index sp_latch sp_overflow sp_buffered sp_zero_in_line bg_enabled sp_enabled sp_active
           scroll_addr_0_4 scroll_addr_5_14 name_io_addr io_addr io_pattern bg_pattern].freeze

  def self.executable
    @executable ||= begin
      dir = Dir.mktmpdir('optcarrot-native-nes')
      Minitest.after_run { FileUtils.remove_entry_secure(dir) }
      source = File.join(dir, 'native_nes.c')
      exe = File.join(dir, 'native_nes')
      template = ERB.new(File.read(File.join(__dir__, 'native_nes.c.in')), trim_mode: '-')
      File.write(source, template.result_with_hash(cpu: CPU.map { "cpu->#{it}" },
                                                   apu: APU.map { "nes->apu->#{it.gsub('.', '->')}" },
                                                   ppu: PPU.map { "nes->ppu->#{it}" }))
      system(ENV.fetch('CC', 'cc'), "-I#{BUILD}", source, File.join(BUILD, 'optcarrot.o'), '-o', exe, exception: true)
      exe
    end
  end

  def self.open(rom)
    result = IO.popen([executable, rom], 'r+b') { |io| yield new(io) }
    raise "NativeNES failed: #{$CHILD_STATUS}" unless $CHILD_STATUS.success?

    result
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

  def run_cpu(nes, dma: false)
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

  def compare_registers(nes, reset: false)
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

  def bank_mapping(writes)
    @io.write('W', writes.size.chr, writes.map { it.pack('vC') }.join)
    [@io.read(4).bytes, @io.read(32_768), @io.read(8192)]
  end

  def chr_memory
    @io.write('S')
    [@io.getbyte == 1, @io.read(8192)]
  end

  def frame_ram(controller = 255)
    @io.write('P', controller.chr)
    @io.read(2048)
  end

  def memory
    @io.write('D')
    @io.read(2048 + 32_768 + 8192)
  end

  def reuses_frame_storage?
    @io.write('A')
    @io.read(1) == 'A'
  end

  def bus_cache_sizes
    @io.write('H')
    @io.read(8).unpack('L*')
  end

  def bus_tags
    @io.write('T')
    %i[fetch store].to_h { [it, @io.read(65_536 * 4).unpack('L*')] }
  end

  def samples
    @io.write('M')
    @io.read(512 * 4).unpack('l*')
  end
end
