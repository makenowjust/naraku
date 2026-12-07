# frozen_string_literal: true

require_relative 'c_code'

module Kikyo
  # The arenas of the places of a function for `CEmitter` (`Escapes`), the
  # release of its `scratch` at its returns, and its `clear`s
  # (kikyo/README.md, "Arenas").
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

    # Empties the object `object` (the C of an Array, a String, a Hash or a
    # Set of `type`, or of one of them or `nil`) of `clear`, after the objects
    # `contents` (`Escapes::Content`) that its items have.
    def clear_object(object, type, contents)
      optional = type.is_a?(Types::Optional)
      type = Types.storage(optional ? type.inner : type)
      if optional
        @out.line("if (#{object} != NULL) {")
        @out.indented { clear_object(object, type, contents) }
        @out.line('}')
        return
      end
      contents.group_by(&:key).each do |key, group|
        index = fresh_index
        @loop_indices.push(index)
        @out.line("for (size_t #{index} = 0; #{index} < #{object}->len; #{index}++) {")
        @out.indented do
          item = type.is_a?(Types::Array) ? "#{object}->items[#{index}]" : "#{object}->entries[#{index}]"
          item = "#{item}.#{key == :keys ? 'key' : 'value'}" if type.is_a?(Types::Map)
          group.each { clear_object(it.field ? "#{item}.#{it.field}" : item, it.type, it.contents) }
        end
        @out.line('}')
        @loop_indices.pop
      end
      @out.line("#{array_fn(type, :clear)}(compiler, #{object});")
    end

    def return_on_error(out)
      out.line('if (err != NK_SUCCESS) {')
      out.indented { out.statement('return ', leave('err'), ';') }
      out.line('}')
    end
  end
end
