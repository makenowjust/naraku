# frozen_string_literal: true

# The translator of parts of the compiler (lib/naraku/compiler) from Ruby to
# C (tools/lib/translator/README.md): it reads the Ruby with Prism and the type
# annotations with the rbs gem, checks the methods against the subset and the
# types, and writes the C.

require_relative 'translator/c_emitter'
require_relative 'translator/c_header'
require_relative 'translator/checker'

module Translator
  # Reads and checks `paths` (with their sources in `sources`, or read): the
  # program and its functions.
  def self.translate(paths, sources: {})
    program = Program.new(paths, sources:)
    functions = Checker.new(program).check_all
    [program, functions]
  end
end
