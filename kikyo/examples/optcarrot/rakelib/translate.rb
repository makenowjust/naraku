# frozen_string_literal: true

require_relative '../../../lib/kikyo'
require_relative 'config'
require File.join(OptcarrotExample::UPSTREAM, 'lib/optcarrot')

module OptcarrotExample
  # CPU#add_mappings accepts RAM and PRG directly for reads and
  # @ram.method(:[]=) for writes. Keep this convention local to Optcarrot.
  class Program < Kikyo::Program
    private

    def method_set_variants(decl, targets)
      return super unless decl.namespace.name == 'Optcarrot::CPU'

      case decl.rbs.name.name
      when :read_handler
        readers = decl.rbs.type.types.grep(RBS::Types::ClassInstance).filter_map do |type|
          next unless type.name.to_s == 'Array'

          array = resolve_type(type, decl.namespace, decl.file, decl.line)
          Kikyo::Types::ArrayTarget.new(array, 0, false)
        end
        readers + targets
      when :write_handler
        ram = decl.namespace.fields.fetch(:ram)
        type, file = ram.type
        array = resolve_type(type, decl.namespace, file, ram.line)
        [Kikyo::Types::ArrayTarget.new(array, 0, true), *super]
      else super
      end
    end
  end

  # The high byte of a word at 0xffff is outside the CPU bus.
  class Checker < Kikyo::Checker
    private

    def receiver_call(receiver, name, args, node)
      return super unless name == :[] && @ns.name == 'Optcarrot::CPU' &&
                          receiver.is_a?(Kikyo::IR::Element) && receiver.array.is_a?(Kikyo::IR::FieldRef)

      type = receiver.type
      case receiver.array.field.name
      when :fetch
        target = Kikyo::Types::MethodTarget.new(@ns, :peek_nop, false)
        cpu = Kikyo::IR::SelfRef.new(Kikyo::Types::Instance.new(@ns), node)
        fallback = Kikyo::IR::ToUnion.new(cpu, type.inner, target, node)
      when :store
        fallback = Kikyo::IR::FieldRef.new(field_of(:poke_nop, node), node)
      else return super
      end
      handler = Kikyo::IR::Choice.new(Kikyo::IR::Present.new(receiver, node), Kikyo::IR::Unwrap.new(receiver, node), fallback, type.inner, node)
      super(handler, name, args, node)
    end
  end

  def self.translate
    signatures = [File.join(ROOT, 'sig/optcarrot.rbs')]
    upstream = %w[nes cpu ppu apu pad rom mapper/uxrom mapper/cnrom mapper/mmc1 mapper/mmc3].map { File.join(UPSTREAM, "lib/optcarrot/#{it}.rb") }
    runtime = Kikyo::Runtime.standard(prefix: 'oc', allocator: File.join(ROOT, 'src/allocator.h.in'))
    project = Kikyo::Project.new(root: 'Optcarrot', prefix: 'oc', runtime:, skip_undeclared: true,
                                 include_dirs: [File.join(ROOT, 'src')], signatures:, allow_recursion: true)
    project.bind_arena('Optcarrot::PPU#setup_lut')
    project.add_instance_methods('Optcarrot::CPU') { Optcarrot::CPU::OptimizedCodeBuilder.new(0, CPU_OPTIONS).build }
    project.add_instance_methods('Optcarrot::PPU') { Optcarrot::PPU::OptimizedCodeBuilder.new(0, PPU_OPTIONS).build }
    program = Program.new(upstream, sources: {}, project:)
    Kikyo::Translation.new(program, Checker.new(program).check_all).verify!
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
