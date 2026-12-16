# frozen_string_literal: true

require 'fileutils'
require_relative '../../lib/kikyo'
require_relative 'tools/host'
require_relative 'tools/device_loops'
require_relative '../../../build/optcarrot-upstream/lib/optcarrot'

build = File.expand_path('../../../build/kikyo-optcarrot', __dir__)
FileUtils.mkdir_p(build)
Dir.chdir(build) do
  host = Host.new
  host.nes
  host.apu
  File.write('devices.rb', DeviceLoops.new(host).generate)
  File.open('coefficients.rb', 'w') do |out|
    out.puts 'module Optcarrot'
    %w[P_0 P_1 P_2 TND_0 TND_1 TND_2].each do |name|
      out.puts "  #{name} = #{Optcarrot::APU::Mixer.const_get(name)} #: u64"
    end
    out.puts 'end'
  end
  host.write
  project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', include_dirs: [build])
  paths = ['coefficients.rb', *%w[nes ppu apu].map { File.join(__dir__, "lib/#{it}.rb") }, 'devices.rb']
  translation = project.compile(paths)
  translation.verify!
  File.write('core.h', translation.header('core.h'))
  paths.each { |path| File.write("#{File.basename(path, '.rb')}.c", translation.source(path, header: 'core.h')) }
  File.open('bindings.h', 'w') do |out|
    translation.cext_bindings(out, inputs: { 'host_value_t' => 'box' }, results: { 'host_value_t' => 'unbox' })
  end
  FileUtils.cp(Dir[File.join(__dir__, 'ext/*')], '.')
  system(RbConfig.ruby, '-rmkmf', '-e', 'create_makefile("optcarrot_native")', exception: true)
  system('make', exception: true)
end
