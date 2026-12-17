# frozen_string_literal: true

require_relative '../kikyo/project'
require_relative '../generated_files'

module Generators
  # Kikyo reads `files` together.
  module CompilerC
    module_function

    def header(out, files, path)
      out.puts translate(files).header(path)
    end

    # `line_directives` adds `#line` directives back to the Ruby, for a debugger.
    def source(out, files, header, path, line_directives)
      out.puts translate(files).source(path, header: header.delete_prefix('include/'), line_directives:)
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
      @translations[files] ||= CompilerTranslation::PROJECT.translate(files)
    end
  end
end
