# frozen_string_literal: true

require_relative '../../../lib/kikyo/c_ruby/dynamic'
require_relative 'paths'

module OptcarrotExample
  def self.write_drivers(out)
    compiler = Kikyo::CRuby::Dynamic.new
    root = File.join(UPSTREAM, 'lib/optcarrot')
    require File.join(UPSTREAM, 'lib/optcarrot')

    compiler.add('opt', File.read("#{root}/opt.rb")) do |_, node|
      !node.is_a?(Prism::DefNode) || node.name != :parse_method_definitions
    end
    # --dump-cpu and --dump-ppu operate on method templates. Extract those
    # templates at build time and resolve the CPU clock names without eval.
    clocks = Optcarrot::CPU.constants.grep(/\ACLK_\d+\z/).to_h { [it.to_s, Optcarrot::CPU.const_get(it)] }
    %w[cpu ppu].each do |name|
      file = "#{root}/#{name}.rb"
      builder = Optcarrot.const_get(name.upcase)::OptimizedCodeBuilder.new(0, [])
      compiler.add(name, File.read(file), constants: { DISPATCH: Optcarrot::CPU::DISPATCH },
                                          file_calls: { parse_method_definitions: builder.parse_method_definitions(file) },
                                          lookups: { eval: clocks }) do |path, node|
        case path.length
        when 0 then node.is_a?(Prism::ModuleNode)
        when 1 then node.is_a?(Prism::ClassNode)
        when 2 then node.is_a?(Prism::ClassNode) && node.constant_path.name == :OptimizedCodeBuilder
        else true
        end
      end
    end
    compiler.add('pad', File.read("#{root}/pad.rb")) do |path, node|
      path.empty? || (path.size == 1 ? node.constant_path.name == :Pad : node.is_a?(Prism::ConstantWriteNode))
    end
    compiler.add('rom', File.read("#{root}/rom.rb")) do |path, node|
      path.size != 2 || (node.is_a?(Prism::DefNode) && node.name == :zip_extract)
    end
    files = %w[driver palette config]
    (files + Dir.glob('driver/*.rb', base: root).map { it.delete_suffix('.rb') }).each do |name|
      compiler.add(name, File.read("#{root}/#{name}.rb"))
    end
    compiler.write(out, entry: %w[opt cpu ppu pad rom] + files)
  end
end
