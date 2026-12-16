# frozen_string_literal: true

require_relative 'native_state'
require_relative '../../../lib/kikyo'
require_relative 'register_map'
require_relative '../../../../build/optcarrot-upstream/lib/optcarrot'
require_relative 'initialization'

module Core
  ROOT = File.expand_path('..', __dir__)

  def self.expand_core(project, device, **config)
    builder = device::OptimizedCodeBuilder
    project.expand_eval(device.name, from: :initialize, arguments: { conf: config.merge(loglevel: 0) },
                                     constants: { OptimizedCodeBuilder: builder },
                                     calls: [builder.method(:new), builder.instance_method(:build)])
  end

  def self.generate
    signatures = [File.join(ROOT, 'sig/optcarrot.rbs')]
    upstream = %w[nes cpu ppu apu pad rom].map { File.expand_path("../optcarrot-upstream/lib/optcarrot/#{it}.rb") }
    nes, registrations = Initialization.new(upstream).run
    cpu = nes.fields.fetch(:cpu)
    fallback = Kikyo::Evaluator::Initialization::Binding.new(cpu, :peek_nop)
    maps, calls = RegisterMap.build(registrations, cpu.fields.fetch(:ram), nes.fields.fetch(:rom).fields.fetch(:prg_ref), fallback)
    # DMC reads can only reach PRG ($8000..$ffff). Static bus dispatch
    # also sees device handlers that could call back into the APU.
    project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', only_signatures: upstream,
                                 include_dirs: [File.join(ROOT, 'lib')], signatures:, allow_recursion: true)
    maps.each_value { |map| project.bind_methods("Optcarrot::CPU::#{map.name}", map.handlers) }
    expand_core(project, Optcarrot::CPU, load_cpu: nil, opt_cpu: [])
    expand_core(project, Optcarrot::PPU, load_ppu: nil, opt_ppu: %i[clock_specialization fastpath])
    translation = project.compile(upstream)
    translation.verify!
    File.open('core.h', 'w') do |out|
      out.puts translation.header('core.h').sub('#include <drivers.h>') { File.read(File.join(ROOT, 'lib/drivers.h')) }
      out.puts 'size_t oc_state_size(void);', 'bool oc_supported(const uint8_t*, size_t);'
      out.puts '// Zero-initialize storage before its first load. Dispose it before freeing.'
      out.puts 'void oc_dispose(void*);'
      out.puts 'oc_nes_t *oc_load(void*, const uint8_t*, size_t);', 'bool oc_frame_valid(const oc_nes_t*);'
    end
    File.open('core.c', 'w') do |out|
      translation.source_paths.each { out.puts translation.source(it, header: 'core.h') }
      out.puts NativeState.new(translation.program, maps).generate(nes, calls)
      out.puts File.read(File.join(ROOT, 'lib/cartridge.c'))
    end
  end
end
