# frozen_string_literal: true

require_relative '../../kikyo/lib/kikyo'
require_relative '../generated_files'

module Generators
  # Kikyo reads `files` together.
  module CompilerC
    module_function

    def header(out, files, path)
      program, functions, analysis = translate(files)
      out.puts Kikyo::CHeader.new(program, functions, path:, analysis:)
    end

    # `line_directives` adds `#line` directives back to the Ruby, for a debugger.
    def source(out, files, header, path, line_directives)
      program, functions, analysis = translate(files)
      emitter = Kikyo::CEmitter.new(program, functions, header: header.delete_prefix('include/'), line_directives:, analysis:)
      out.puts emitter.source(path)
    end

    # The translation unit of `parts`, given by their paths from the root.
    def unity(out, path, parts)
      out.puts "// #{GeneratedFiles.notice(__FILE__)}"
      out.puts
      dir = Pathname(File.dirname(path))
      parts.each { out.puts "#include \"#{Pathname(it).relative_path_from(dir)}\"" }
    end

    # Read once in a process for the files generated together.
    def translate(files)
      @translations ||= {}
      @translations[files] ||= begin
        program, functions = Kikyo.translate(files)
        [program, functions, Kikyo::Escapes.analyze(functions)]
      end
    end
  end
end
