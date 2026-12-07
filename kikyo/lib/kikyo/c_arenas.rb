# frozen_string_literal: true

require_relative 'c_code'

module Kikyo
  # The arenas of the places of a function for `CEmitter` (`Escapes`), and
  # the release of its `scratch` at its returns (kikyo/README.md, "Arenas").
  module CArenas
    include CCode

    private

    # The C of the arena of the place `ir` (`Escapes`): `arena` or `scratch`.
    def arena_for(ir) = text(@escapes_of.arena_of(ir))

    # The C of a value that the function returns (`nk_error_t`), after the
    # release of its `scratch` if it releases it.
    def leave(value)
      value = text(value) if value.is_a?(String)
      return value unless @releases

      Call.new('ink_compiler_leave', [text('scratch'), text('scratch_mark'), value])
    end

    def return_on_error(out)
      out.line('if (err != NK_SUCCESS) {')
      out.indented { out.statement('return ', leave('err'), ';') }
      out.line('}')
    end
  end
end
