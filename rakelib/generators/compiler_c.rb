# frozen_string_literal: true

require_relative '../../kikyo/lib/kikyo'

module Generators
  # The generator of the C of the parts of the compiler translated from Ruby
  # by Kikyo (kikyo/lib/kikyo.rb): the header include/naraku/internal/compiler.h,
  # and the source of each translated file (`CompilerTranslation.source`:
  # lib/naraku/compiler/pass/build.rb is src/compiler/generated/pass/build.c).
  # `files` are the translated files (rakelib/translated_files.rb), which Kikyo
  # reads together. The C says that Kikyo generated it.
  module CompilerC
    module_function

    # The header `path`.
    def header(out, files, path)
      out.puts Kikyo::CHeader.new(*translate(files), path:)
    end

    # The source of the translated file `path`, which includes `header`. With
    # `line_directives`, the functions have `#line` directives back to the
    # Ruby, for a debugger (`LINE_DIRECTIVES=1 rake generate`; not in the files
    # of the repository).
    def source(out, files, header, path, line_directives)
      emitter = Kikyo::CEmitter.new(*translate(files), header: header.delete_prefix('include/'), line_directives:)
      out.puts emitter.source(path)
    end

    # The program and the functions of the translated files, read once in a
    # process for the files generated together.
    def translate(files)
      @translations ||= {}
      @translations[files] ||= Kikyo.translate(files)
    end
  end
end
