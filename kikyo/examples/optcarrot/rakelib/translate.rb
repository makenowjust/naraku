# frozen_string_literal: true

require_relative '../../../lib/kikyo'
require_relative 'paths'
require File.join(OptcarrotExample::UPSTREAM, 'lib/optcarrot')

module OptcarrotExample
  CPU_OPTIONS = [].freeze
  PPU_OPTIONS = %i[clock_specialization fastpath batch_render_pixels split_show_mode split_a12_checks].freeze

  def self.compile
    signatures = [File.join(ROOT, 'sig/optcarrot.rbs')]
    upstream = %w[nes cpu ppu apu pad rom mapper/uxrom mapper/cnrom mapper/mmc1 mapper/mmc3].map { File.join(UPSTREAM, "lib/optcarrot/#{it}.rb") }
    # DMC reads can only reach PRG ($8000..$ffff). Static bus dispatch
    # also sees handlers that could call back into the APU.
    runtime = Kikyo::Runtime.standard(prefix: 'oc', allocator: File.join(ROOT, 'src/allocator.h.in'))
    project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', runtime:, only_signatures: upstream,
                                 include_dirs: [File.join(ROOT, 'src')], signatures:, allow_recursion: true)
    project.bind_arena('Optcarrot::PPU#setup_lut')
    from = { 'Optcarrot::CPU' => :reset, 'Optcarrot::APU' => :reset_mapping, 'Optcarrot::PPU' => :reset,
             'Optcarrot::ROM' => :reset, 'Optcarrot::Pads' => :reset,
             'Optcarrot::UxROM' => :reset, 'Optcarrot::CNROM' => :reset, 'Optcarrot::MMC1' => :reset,
             'Optcarrot::MMC3' => :reset }
    project.infer_methods('Optcarrot::CPU::read_handler', from:, call: :add_mappings, argument: 1)
    project.infer_methods('Optcarrot::CPU::write_handler', from:, call: :add_mappings, argument: 2,
                                                           extra: [Optcarrot::CPU.method(:poke_nop)])
    project.add_instance_methods('Optcarrot::CPU') { Optcarrot::CPU::OptimizedCodeBuilder.new(0, CPU_OPTIONS).build }
    project.add_instance_methods('Optcarrot::PPU') { Optcarrot::PPU::OptimizedCodeBuilder.new(0, PPU_OPTIONS).build }
    project.compile(upstream).verify!
  end

  def self.write_translation(translation, dir)
    File.open(File.join(dir, 'optcarrot.h'), 'w') do |out|
      out.puts translation.header('optcarrot.h')
      out.puts File.read(File.join(ROOT, 'src/rom.h'))
      out.puts File.read(File.join(ROOT, 'standalone/nes.h')) if dir == STANDALONE
    end
    File.open(File.join(dir, 'optcarrot.c'), 'w') do |out|
      translation.source_paths.each { out.puts translation.source(it, header: 'optcarrot.h') }
      out.puts File.read(File.join(ROOT, 'src/rom.c'))
      if dir == STANDALONE
        out.puts File.read(File.join(ROOT, 'standalone/drivers.c'))
        out.puts File.read(File.join(ROOT, 'standalone/nes.c'))
      end
    end
  end
end
