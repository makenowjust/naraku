# frozen_string_literal: true

require_relative '../../kikyo/lib/kikyo'

module Generators
  # The C of the parts of the compiler that Kikyo translates. Kikyo reads `files` together.
  module CompilerC
    module_function

    def header(out, files, path)
      out.puts Kikyo::CHeader.new(*translate(files), path:)
    end

    # With `line_directives`, the functions have `#line` directives back to the
    # Ruby, for a debugger.
    def source(out, files, header, path, line_directives)
      emitter = Kikyo::CEmitter.new(*translate(files), header: header.delete_prefix('include/'), line_directives:)
      out.puts emitter.source(path)
    end

    # Read once in a process for the files generated together.
    def translate(files)
      @translations ||= {}
      @translations[files] ||= Kikyo.translate(files)
    end
  end
end
