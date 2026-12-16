# frozen_string_literal: true

require_relative 'native_state'
require_relative '../../../lib/kikyo'
require_relative 'register_map'
require_relative '../../../../build/optcarrot-upstream/lib/optcarrot'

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
    File.binwrite('blank.nes', "NES\x1a\x01\x01".ljust(16 + 16_384 + 8192, "\0"))
    nes = Optcarrot::NES.new(['--headless', 'blank.nes'])
    nes.reset
    maps = %i[fetch store].to_h { [it, RegisterMap.new(nes, it)] }
    File.write('support.rb', RegisterMap.support(maps))
    upstream = %w[nes cpu ppu apu pad rom].map { File.expand_path("../optcarrot-upstream/lib/optcarrot/#{it}.rb") }
    # DMC reads can only reach PRG ($8000..$ffff). Static bus dispatch
    # also sees device handlers that could call back into the APU.
    project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', only_signatures: upstream,
                                 include_dirs: [File.join(ROOT, 'lib')], signatures:, allow_recursion: true)
    maps.each_value { |map| project.bind_methods("Optcarrot::CPU::#{map.name}::handler", map.handlers) }
    expand_core(project, Optcarrot::CPU, load_cpu: nil, opt_cpu: [])
    expand_core(project, Optcarrot::PPU, load_ppu: nil, opt_ppu: %i[clock_specialization fastpath])
    paths = [*Dir[File.join(ROOT, 'lib/support/*.rb')], 'support.rb', *upstream]
    translation = project.compile(paths)
    translation.verify!
    File.open('core.h', 'w') do |out|
      out.puts translation.header('core.h').sub('#include <drivers.h>') { File.read(File.join(ROOT, 'lib/drivers.h')) }
      out.puts 'size_t oc_state_size(void);', 'bool oc_supported(const uint8_t*, size_t);'
      out.puts 'oc_nes_t *oc_load(void*, const uint8_t*, size_t);', 'bool oc_frame_valid(const oc_nes_t*);'
    end
    File.open('core.c', 'w') do |out|
      paths.each { out.puts translation.source(it, header: 'core.h') }
      out.puts NativeState.new(translation.program, maps).generate(nes)
      out.puts File.read(File.join(ROOT, 'lib/cartridge.c'))
    end
  ensure
    nes&.dispose
  end
end
