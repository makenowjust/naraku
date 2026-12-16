# frozen_string_literal: true

require 'fileutils'
require_relative 'tools/native_state'
require_relative '../../lib/kikyo'
require_relative 'tools/register_map'
require_relative 'tools/standalone_loops'
require_relative '../../../build/optcarrot-upstream/lib/optcarrot'

build = File.expand_path('../../../build/kikyo-optcarrot-standalone', __dir__)
FileUtils.mkdir_p(build)
Dir.chdir(build) do
  signatures = %w[optcarrot standalone].map { File.join(__dir__, "sig/#{it}.rbs") }
  loops = StandaloneLoops.new(signatures, RegisterMap.new(standalone: true))
  File.write('devices.rb', loops.generate)
  File.write('support.rb', loops.frame_support)
  upstream = %w[nes cpu ppu apu pad].map { File.expand_path("../optcarrot-upstream/lib/optcarrot/#{it}.rb") }
  project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', only_signatures: upstream,
                               signatures:, overlays: ['devices.rb'])
  paths = [File.join(__dir__, 'lib/support/ports.rb'), File.join(__dir__, 'standalone/buffer.rb'), 'support.rb', *upstream]
  translation = project.compile(paths)
  translation.verify!
  File.open('core.h', 'w') do |out|
    out.puts translation.header('core.h')
    out.puts 'oc_nes_t *oc_machine(bool vertical);'
  end
  File.open('core.c', 'w') do |out|
    paths.each { out.puts translation.source(it, header: 'core.h') }
    out.puts NativeState.new(translation.program).generate
  end
  FileUtils.cp(File.join(__dir__, 'standalone/main.c'), '.')
  system(ENV.fetch('CC', 'cc'), '-std=c11', '-O3', '-DNDEBUG', '-I.', 'core.c', 'main.c', '-o', 'optcarrot', exception: true)
end
