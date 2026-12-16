# frozen_string_literal: true

# Generate a small C API for the Ruby objects shared with unconverted devices.
# Kikyo reads the same prototypes that the extension implements.
class Host
  TYPES = { value: 'host_value_t', void: 'void', bool: 'bool', u32: 'uint32_t', i32: 'int32_t', i64: 'int64_t', u64: 'uint64_t' }.freeze
  BOX = { value: 'box', bool: 'RTEST', u32: 'NUM2UINT', i32: 'NUM2INT', i64: 'NUM2LL', u64: 'NUM2ULL' }.freeze
  UNBOX = { value: 'unbox', bool: 'boolean', u32: 'UINT2NUM', i32: 'INT2NUM', i64: 'LL2NUM', u64: 'ULL2NUM' }.freeze

  def initialize
    @functions = {}
  end

  def define(name, inputs, result, expression)
    args = inputs.each_with_index.map { |type, i| "#{TYPES.fetch(type)} x#{i}" }
    signature = "#{TYPES.fetch(result)} host_#{name}(#{args.empty? ? 'void' : args.join(', ')})"
    body = result == :void ? expression : "return #{BOX.fetch(result)}(#{expression})"
    entry = [signature, body]
    raise "conflicting host function #{name}" if @functions.fetch(name.to_s, entry) != entry

    @functions[name.to_s] = entry
  end

  def field(name, type = :value, ivar: name)
    define(name, [:value], type, %(rb_ivar_get(unbox(x0), rb_intern("@#{ivar}"))))
    define("set_#{name}", [:value, type], :void, %(rb_ivar_set(unbox(x0), rb_intern("@#{ivar}"), #{UNBOX.fetch(type)}(x1))))
  end

  def call(name, args = [], result = :void, method: name, owner: nil)
    receiver = owner ? %(rb_path2class("Optcarrot::#{owner}")) : 'unbox(x0)'
    inputs = owner ? [] : [:value]
    values = args.each_with_index.map { |type, i| "#{UNBOX.fetch(type)}(x#{i + inputs.size})" }
    params = [receiver, %(rb_intern("#{method}")), args.size, *values]
    define(name, inputs + args, result, "rb_funcall(#{params.join(', ')})")
  end

  def nes
    %i[conf cpu ppu apu rom video audio input pads frame_target fps fps_history].each { field(it) }
    field(:buttons, :u32)
    field(:strobe, :bool)
    # Keep the sign bit when shifting the NES controller serial stream.
    define(:stream, [:value], :u32, 'rb_ivar_get(unbox(x0), rb_intern("@stream"))')
    define(:set_stream, %i[value u32], :void, 'rb_ivar_set(unbox(x0), rb_intern("@stream"), INT2NUM((int32_t)x1))')
    field(:frame, :u64)
    call(:config, [:value], :value, owner: 'Config', method: :new)
    call(:drivers, [:value], :value, owner: 'Driver', method: :load)
    call(:new_cpu, [:value], :value, owner: 'CPU', method: :new)
    call(:new_apu, [:value] * 4, :value, owner: 'APU', method: :new)
    call(:new_ppu, [:value] * 3, :value, owner: 'PPU', method: :new)
    call(:load_rom, [:value] * 3, :value, owner: 'ROM', method: :load)
    call(:new_pads, [:value] * 3, :value, owner: 'Pads', method: :new)
    call(:connect_apu, [:value], method: :apu=)
    call(:connect_ppu, [:value], method: :ppu=)
    %i[reset boot load_battery vsync step].each { call(it) }
    define(:nrom, [:value], :bool, 'rb_ivar_get(unbox(x0), rb_intern("kikyo_cartridge"))')
    define(:native_steps, [:value], :bool, 'boolean(CLASS_OF(unbox(x0)) == rb_path2class("Optcarrot::NES"))')
    define(:run, [:value], :void, 'cpu_run(unbox(x0))')
    define(:finish_audio, [:value], :void, 'apu_vsync(unbox(x0))')
    define(:blank, %i[value value], :void, 'while (RARRAY_LEN(unbox(x0)) < 256 * 240) rb_ary_push(unbox(x0), unbox(x1))')
    define(:history, [:value], :bool, 'unbox(host_fps_history(x0))')
    define(:deliver, [:value], :value, 'deliver_frame(unbox(x0))')
    %i[spec palette].each { call(it, [], :value) }
    %i[output_pixels output].each { field(it) }
    field(:loglevel, :u32)
    call(:frames, [], :u64)
    %i[print_fps_history print_p95fps].each { field(it, :bool) }
    define(:at, %i[value u32], :value, 'rb_ary_entry(unbox(x0), x1)')
    define(:array, [], :value, 'rb_ary_new()')
    define(:nothing, [], :value, 'Qnil')
    define(:number, [:u64], :value, 'ULL2NUM(x0)')
    define(:finished, [:value], :bool, 'rb_equal(unbox(host_frame_target(x0)), ULL2NUM(host_frame(x0)))')
    define(:log_frame, [:value], :void, 'rb_funcall(unbox(host_conf(x0)), rb_intern("info"), 1, rb_sprintf("frame %llu", (unsigned long long)host_frame(x0)))')
  end

  def ppu
    %i[io_latch io_buffer vram_addr_inc coloring emphasis bg_pattern_base_15].each { field(it, :u32) }
    %i[scroll_toggle chr_mem_writable].each { field(it, :bool) }
    field(:palette_ram)
    field(:colors, ivar: :palette)
    define(:draw, [:value], :void, 'ppu_run(unbox(x0))')
    define(:put, %i[value u32 value], :void, 'rb_ary_store(unbox(x0), x1, unbox(x2))')
  end

  def apu
    %i[buffer mixer].each { field(it) }
    %i[rate_counter frame_counter dmc_clock frame_irq_clock].each { field(it, :i64) }
    %i[settings_rate rate_clock fixed_clock].each { field(it, :u32) }
    %i[out_buffer out_dac dma_buffer dma_address dma_length_counter regs_address regs_length_counter frame_irq_repeat].each { field(it, :u32) }
    %i[loop irq_enable].each { field(it, :bool) }
    field(:out_shifter, :u32)
    field(:out_active, :bool)
    field(:dma_buffered, :bool)
    field(:clk_total, :u64)
    { forms: 'Pulse::WAVE_FORM', lengths: 'LengthCounter::LUT', noise_periods: 'Noise::LUT', dmc_periods: 'DMC::LUT',
      short_noise: 'Noise::NEXT_BITS_6', long_noise: 'Noise::NEXT_BITS_1', sequences: 'OSCILLATOR_CLOCKS' }.each do |name, path|
      parts = path.split('::')
      key = parts.pop
      owner = ['Optcarrot::APU', *parts].join('::')
      define(name, [], :value, %(rb_const_get(rb_path2class("#{owner}"), rb_intern("#{key}"))))
    end
    %i[oscillator_clocks length_counter].each { field(it) }
    %i[frame_divider count volume_base fixed linear_counter linear_counter_load wave_length sweep_rate sweep_shift sweep_count].each { field(it, :u32) }
    %i[enabled looping constant valid_freq linear_counter_start sweep_reload].each { field(it, :bool) }
    field(:restart, :bool, ivar: :reset)
    field(:level, :u32, ivar: :volume)
    field(:sweep_increase, :i32)
    define(:reload, [:value], :bool, 'boolean(rb_ivar_get(unbox(x0), rb_intern("@status")) == ID2SYM(rb_intern("reload")))')
    define(:set_reload, %i[value bool], :void, 'rb_ivar_set(unbox(x0), rb_intern("@status"), ID2SYM(x1 ? rb_intern("reload") : rb_intern("counting")))')
    define(:add_frame_ticks, %i[value u32], :void, 'host_set_frame_counter(x0, host_frame_counter(x0) + (int64_t)x1)')
    field(:pulse_a, ivar: 'pulse_0')
    field(:pulse_b, ivar: 'pulse_1')
    %i[triangle noise dmc].each { field(it) }
    %i[acc prev].each { field(it, :i64) }
    field(:feedback, :i32, ivar: :next)
    %i[rate freq timer amp].each { field(it, :u64) }
    %i[lin_sample cur_sample].each { field(it, :i64) }
    %i[form shifter envelope].each { field(it) }
    field(:volume, :u64, ivar: :output)
    field(:position, :u32, ivar: :step)
    field(:bits, :u32)
    field(:active, :bool)
    define(:append_sample, %i[value i32], :void, 'rb_ary_push(unbox(x0), INT2NUM(x1))')
    define(:length, [:value], :u32, 'LONG2NUM(RARRAY_LEN(unbox(x0)))')
    define(:array_clear, [:value], :void, 'rb_ary_clear(unbox(x0))')
    define(:concat, %i[value value], :void, 'rb_ary_concat(unbox(x0), unbox(x1))')
  end

  def write(profile: nil)
    File.open('host.h', 'w') do |out|
      out.puts '#pragma once', '#include <stdint.h>', '#include <stddef.h>', '#include <stdbool.h>'
      out.puts 'typedef struct { size_t bits; } host_value_t;'
      @functions.each_value { |signature, _| out.puts "#{signature};" }
    end
    File.open('host.c', 'w') do |out|
      out.puts '#include "values.h"'
      next profile.write(out, @functions) if profile

      @functions.each_value { |signature, body| out.puts "#{signature} { #{body}; }" }
    end
  end
end
