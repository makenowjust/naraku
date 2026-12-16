# frozen_string_literal: true

require 'open3'
require 'tmpdir'

require_relative 'c_emitter'
require_relative 'c_header'
require_relative 'c_ruby'

module Kikyo
  # Share analysis across the header, all source files and the mapping report.
  class Translation
    include CCode

    attr_reader :program, :functions

    def initialize(program, functions)
      @project = program.project
      @program = program
      @functions = functions
      @analysis = Escapes.analyze(functions)
    end

    def header(path)
      CHeader.new(program, functions, path:, analysis: @analysis).to_s
    end

    def source(path, header:, line_directives: false)
      CEmitter.new(program, functions, header:, line_directives:, analysis: @analysis).source(path)
    end

    def source_paths = functions.map { it.decl.source_path }.uniq | program.tables.map(&:path)

    def cext_exports = functions.map(&:decl).select(&:cext)

    # Emit a separate C fragment. The host chooses where to register the methods.
    def cext_bindings(out, prefix: 'c', register: nil, **)
      CRuby::Exports.new(@project, prefix:, **).write(out, cext_exports, register:)
    end

    def cext_class_bindings(out, owner:, register:, prefix: 'native', **)
      ns = program.namespaces.fetch(owner)
      CRuby::ClassBindings.new(@project, prefix:, embedded: @analysis.embedded, **).write_class(out, ns, cext_exports, register:)
    end

    # Check precisely the operations used by this translation, including inline functions and macros.
    def verify!
      Dir.mktmpdir('kikyo') do |dir|
        name = 'kikyo_check.h'
        File.write(File.join(dir, name), header(name))
        paths = source_paths
        paths = [nil] if paths.empty?
        paths.each do |path|
          unit = path ? source(path, header: name) : "#include <#{name}>"
          _, err, status = Open3.capture3(@project.clang, '-x', 'c', '-std=c99', '-Werror', '-fsyntax-only',
                                          "-I#{dir}", *@project.include_dirs.map { "-I#{it}" }, '-', stdin_data: unit)
          raise Error.new(path || name, 1, err) unless status.success?
        end
      end
      self
    end

    def report(out)
      out.puts '# Ruby methods and their C functions', ''
      calls = {}
      functions.group_by { it.decl.file.path }.each do |path, group|
        out.puts "## `#{path}`", '', '| Line | Ruby | C |', '| ---: | --- | --- |'
        group.each do |function|
          decl = function.decl
          ret, call = signature(decl)
          label = decl.body_of ? "#{decl.body_of} (rescue body)" : decl.to_s
          out.puts "| #{decl.node.location.start_line} | `#{label.gsub('|', '&#124;')}` | `#{ret} #{call.flat}` |"
          IR.walk(function.body) { calls[it.function.name] = it.function if it.is_a?(IR::CCall) }
        end
        out.puts
      end
      out.puts '# Imported C functions used by Ruby', ''
      out.puts '| Ruby | C | Ruby results | C outputs | Return convention |', '| --- | --- | --- | --- | --- |'
      calls.sort.each do |name, fn|
        prefix = program.c_api.prefix_of(name)
        mod = program.c_modules.find { it.prefix == prefix }
        args = fn.inputs.map { it.params.first.name }.join(', ')
        ruby = "#{mod.name}.#{name.delete_prefix("#{prefix}_")}(#{args})"
        outputs = fn.outputs.map { |o| "#{o.param.name} (#{o.fixed || o.kind})" }.join(', ')
        out.puts "| `#{ruby}` | `#{name}` | #{fn.results.join(', ')} | #{outputs} | #{fn.returned.kind} |"
      end
    end
  end
end
