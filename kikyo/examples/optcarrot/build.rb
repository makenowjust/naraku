# frozen_string_literal: true

require 'fileutils'
require_relative '../../lib/kikyo'
require_relative 'tools/host'
require_relative 'tools/cpu_support'
require_relative 'tools/device_loops'
require_relative '../../../build/optcarrot-upstream/lib/optcarrot'

build = File.expand_path('../../../build/kikyo-optcarrot', __dir__)
if ARGV.delete('--profile')
  require_relative 'tools/host_profile'
  profile = HostProfile.new
  build += '-profile'
end
FileUtils.mkdir_p(build)
Dir.chdir(build) do
  signatures = Dir[File.join(__dir__, 'sig/*.rbs')]
  host = Host.new
  host.nes
  host.apu
  host.ppu
  File.write('cpu_support.rb', CPUSupport.generate(host))
  loops = DeviceLoops.new(host, signatures)
  File.write('devices.rb', loops.generate)
  File.write('ppu_support.rb', loops.ppu_support)
  host.write(profile:)
  project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', include_dirs: [build], only_signatures: true,
                               signatures:,
                               replacements: ['devices.rb', *Dir[File.join(__dir__, 'replacements/*.rb')]])
  upstream = File.expand_path('../optcarrot-upstream/lib/optcarrot')
  paths = [File.join(__dir__, 'lib/helpers.rb'), File.join(__dir__, 'lib/ports.rb'), 'cpu_support.rb', 'ppu_support.rb',
           *%w[nes cpu ppu apu pad].map { File.join(upstream, "#{it}.rb") }, File.join(__dir__, 'lib/channels.rb'), File.join(__dir__, 'lib/oscillators.rb'),
           File.join(__dir__, 'lib/audio_ports.rb')]
  translation = project.compile(paths)
  translation.verify!
  File.write('core.h', translation.header('core.h'))
  paths.each { |path| File.write("#{File.basename(path, '.rb')}.c", translation.source(path, header: 'core.h')) }
  File.open('bindings.h', 'w') do |out|
    receivers = %w[nes cpu apu].to_h do |name|
      ["oc_#{name}_t", { reader: "load_#{name}", arity: 1, by_value: true }]
    end
    translation.cext_bindings(out, receivers:)
  end
  FileUtils.cp(Dir[File.join(__dir__, 'ext/*')], '.')
  sources = %w[host.c extension.c] + paths.map { "#{File.basename(it, '.rb')}.c" }
  config = <<~RUBY
    # Let the optimizer inline across generated translation units when supported.
    if try_link('int main(void){return 0;}', '-flto')
      $CFLAGS << ' -flto'
      $LDFLAGS << ' -flto'
    end
    $defs << '-DOC_PROFILE' if #{!profile.nil?}
    $srcs = #{sources.inspect}
    create_makefile('optcarrot_native')
  RUBY
  system(RbConfig.ruby, '-rmkmf', '-e', config, exception: true)
  system('make', exception: true)
  if profile
    require File.join(build, 'optcarrot_native')
    profile.run(File.expand_path('../optcarrot-upstream/examples/Lan_Master.nes'))
  end
end
