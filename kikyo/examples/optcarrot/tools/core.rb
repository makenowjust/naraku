# frozen_string_literal: true

require_relative 'native_state'
require_relative '../../../lib/kikyo'
require_relative 'register_map'
require_relative 'standalone_loops'
require_relative '../../../../build/optcarrot-upstream/lib/optcarrot'

module Core
  ROOT = File.expand_path('..', __dir__)

  def self.generate
    signatures = %w[optcarrot standalone].map { File.join(ROOT, "sig/#{it}.rbs") }
    loops = StandaloneLoops.new(signatures, RegisterMap.new(standalone: true))
    File.write('devices.rb', loops.generate)
    File.write('support.rb', loops.frame_support)
    upstream = %w[nes cpu ppu apu pad].map { File.expand_path("../optcarrot-upstream/lib/optcarrot/#{it}.rb") }
    project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', only_signatures: upstream,
                                 signatures:, overlays: ['devices.rb'])
    paths = [File.join(ROOT, 'lib/support/ports.rb'), File.join(ROOT, 'standalone/buffer.rb'), 'support.rb', *upstream]
    translation = project.compile(paths)
    translation.verify!
    File.open('core.h', 'w') do |out|
      out.puts translation.header('core.h')
      out.puts 'void oc_init_tiles(void);', 'size_t oc_state_size(void);', 'bool oc_supported(const uint8_t*, size_t);'
      out.puts 'oc_nes_t *oc_load(void*, const uint8_t*, size_t);', 'bool oc_frame_valid(const oc_nes_t*);'
    end
    File.open('core.c', 'w') do |out|
      paths.each { out.puts translation.source(it, header: 'core.h') }
      out.puts NativeState.new(translation.program).generate
      out.puts File.read(File.join(ROOT, 'lib/cartridge.c'))
    end
  end
end
