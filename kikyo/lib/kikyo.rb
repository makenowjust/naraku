# frozen_string_literal: true

# Kikyo translates parts of the compiler (lib/naraku/compiler) from Ruby to C.

require_relative 'kikyo/c_emitter'
require_relative 'kikyo/c_header'
require_relative 'kikyo/checker'

module Kikyo
  # Reads and checks `paths`: the program and its functions.
  def self.translate(paths, sources: {})
    program = Program.new(paths, sources:)
    functions = Checker.new(program).check_all
    [program, functions]
  end
end
