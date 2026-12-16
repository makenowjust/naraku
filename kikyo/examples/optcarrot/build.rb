# frozen_string_literal: true

require 'fileutils'
require_relative '../../lib/kikyo'
require_relative 'tools/host'
require_relative 'tools/cpu_support'
require_relative 'tools/register_map'
require_relative 'tools/apu_support'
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
  signatures = %w[optcarrot extension].map { File.join(__dir__, "sig/#{it}.rbs") }
  host = Kikyo::CRuby::Host.new(File.join(__dir__, 'sig/host.rbs'), prefix: 'host', expressions: HOST_EXPRESSIONS)
  host.write(build, include_header: 'values.h', &profile&.method(:write))
  bus = RegisterMap.new
  File.write('apu_support.rb', APUSupport.generate(bus))
  File.write('cpu_support.rb', CPUSupport.generate)
  loops = DeviceLoops.new(signatures, bus)
  File.write('devices.rb', loops.generate)
  File.write('frame_support.rb', loops.frame_support)
  upstream = %w[nes cpu ppu apu pad].map { File.expand_path("../optcarrot-upstream/lib/optcarrot/#{it}.rb") }
  project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', include_dirs: [build], only_signatures: upstream,
                               signatures:, hosts: [host],
                               overlays: ['devices.rb', *Dir[File.join(__dir__, 'lib/overlay/*.rb')]])
  paths = [*Dir[File.join(__dir__, 'lib/support/*.rb')], 'apu_support.rb', 'cpu_support.rb', 'frame_support.rb', *upstream]
  translation = project.compile(paths)
  translation.verify!
  File.write('core.h', translation.header('core.h'))
  paths.each { |path| File.write("#{File.basename(path, '.rb')}.c", translation.source(path, header: 'core.h')) }
  File.open('bindings.h', 'w') do |out|
    receivers = %w[nes cpu apu].to_h do |name|
      ["oc_#{name}_t", { reader: "load_#{name}", arity: 1, by_value: true }]
    end
    receivers.fetch('oc_apu_t')[:writer] = 'oc_apu_save_clock'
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
    # Keep generated functions local so LTO can specialize internal calls.
    append_cflags('-fvisibility=hidden')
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
