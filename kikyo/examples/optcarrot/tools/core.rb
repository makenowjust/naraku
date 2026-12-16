# frozen_string_literal: true

require_relative '../../../lib/kikyo'
require_relative '../../../../build/optcarrot-upstream/lib/optcarrot'

module Core
  ROOT = File.expand_path('..', __dir__)

  def self.expand_core(project, device, **config)
    builder = device::OptimizedCodeBuilder
    project.expand_eval(device.name, from: :initialize, arguments: { conf: config.merge(loglevel: 0) },
                                     constants: { OptimizedCodeBuilder: builder },
                                     calls: [builder.method(:new), builder.instance_method(:build)])
  end

  def self.generate(extension: false)
    signatures = [File.join(ROOT, 'sig/optcarrot.rbs')]
    upstream = %w[nes cpu ppu apu pad rom].map { File.expand_path("../optcarrot-upstream/lib/optcarrot/#{it}.rb") }
    # DMC reads can only reach PRG ($8000..$ffff). Static bus dispatch
    # also sees device handlers that could call back into the APU.
    project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', only_signatures: upstream,
                                 include_dirs: [File.join(ROOT, 'lib')], signatures:, allow_recursion: true)
    from = { 'Optcarrot::CPU' => :reset, 'Optcarrot::APU' => :reset_mapping, 'Optcarrot::PPU' => :reset,
             'Optcarrot::ROM' => :reset, 'Optcarrot::Pads' => :reset }
    project.infer_methods('Optcarrot::CPU::read_handler', from:, call: :add_mappings, argument: 1,
                                                          offsets: { ['Optcarrot::ROM', :@prg_ref] => 0x8000 })
    project.infer_methods('Optcarrot::CPU::write_handler', from:, call: :add_mappings, argument: 2,
                                                           extra: [Optcarrot::CPU.method(:poke_nop)])
    expand_core(project, Optcarrot::CPU, load_cpu: nil, opt_cpu: [])
    expand_core(project, Optcarrot::PPU, load_ppu: nil, opt_ppu: %i[clock_specialization fastpath])
    translation = project.compile(upstream)
    translation.verify!
    bindings(translation) if extension
    File.open('core.h', 'w') do |out|
      out.puts translation.header('core.h').sub('#include <drivers.h>') { File.read(File.join(ROOT, 'lib/drivers.h')) }
      out.puts 'size_t oc_state_size(void);', 'bool oc_supported(const uint8_t*, size_t);'
      out.puts '// Zero-initialize storage before its first load. Dispose it before freeing.'
      out.puts 'void oc_dispose(void*);'
      out.puts <<~C
        typedef void (*oc_init_fn)(oc_context_t*, oc_arena_t*, oc_nes_t*, oc_config_t*);
        typedef void (*oc_reset_fn)(oc_context_t*, oc_arena_t*, oc_nes_t*);
        oc_nes_t *oc_load_configured(void*, const uint8_t*, size_t, const oc_config_t*, oc_init_fn, oc_reset_fn);
      C
      out.puts 'oc_nes_t *oc_load(void*, const uint8_t*, size_t);', 'bool oc_frame_valid(const oc_nes_t*);'
    end
    File.open('core.c', 'w') do |out|
      translation.source_paths.each { out.puts translation.source(it, header: 'core.h') }
      out.puts File.read(File.join(ROOT, 'lib/cartridge.c'))
    end
  end

  def self.bindings(translation)
    inputs = {}
    %w[oc_pads_keydown oc_pads_keyup].each do |name|
      inputs[[name, :pad]] = 'controller_index'
      inputs[[name, :btn]] = 'button_index'
    end
    File.open('bindings.h', 'w') do |out|
      translation.cext_class_bindings(
        out, owner: 'Optcarrot::NES', prefix: 'machine', register: 'register_machine',
             storage: { handle: 'Machine', size: 'oc_state_size', dispose: 'oc_dispose', load: 'load_cartridge', reload: :reset },
             prepare: 'native_options', around: { 'oc_nes_step' => 'with_drivers' }, inputs:,
             results: { 'uint64_t?' => 'optional_frame' },
             readers: { ['Optcarrot::NES', :fps_history] => 'history_array',
                        ['Optcarrot::CPU', :ram] => 'snapshot_ram', ['Optcarrot::APU', :output] => 'snapshot_samples',
                        ['Optcarrot::PPU', :output_pixels] => 'snapshot_pixels' },
             rename: { ['Optcarrot::CPU', :clk_total] => :total_clock, ['Optcarrot::CPU', :_pc] => :pc }
      )
    end
  end
end
