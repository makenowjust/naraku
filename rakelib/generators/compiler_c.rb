# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/translator'

module Generators
  # The generator of the C of the parts of the compiler translated from Ruby
  # (tools/lib/translator.rb): the header include/naraku/internal/compiler.h,
  # and the source of each translated file (src/compiler/generated/NAME.c).
  # `files` are the translated files (rakelib/translated_files.rb), which the
  # translator reads together.
  module CompilerC
    GENERATOR = GeneratedFiles.source_path(__FILE__)

    module_function

    def header(out, files)
      out.puts Translator::CHeader.new(*translate(files), generator: GENERATOR)
    end

    # The source of the translated file `path`, which includes `header`. With
    # `line_directives`, the functions have `#line` directives back to the
    # Ruby, for a debugger (`LINE_DIRECTIVES=1 rake generate`; not in the files
    # of the repository).
    def source(out, files, header, path, line_directives)
      emitter = Translator::CEmitter.new(*translate(files), generator: GENERATOR, header: header.delete_prefix('include/'),
                                                            line_directives:)
      out.puts emitter.source(path)
    end

    # The program and the functions of the translated files, read once in a
    # process for the files generated together.
    def translate(files)
      @translations ||= {}
      @translations[files] ||= Translator.translate(files)
    end
  end
end
