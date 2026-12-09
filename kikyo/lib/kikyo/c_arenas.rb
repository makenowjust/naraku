# frozen_string_literal: true

require_relative 'c_code'

module Kikyo
  # The arenas of the places of a function for `CEmitter`, the release of
  # its `scratch` at its exit, and its `clear`s.
  module CArenas
    include CCode

    private

    # The C of the arena of the place `ir`: `arena` or `scratch`.
    def arena_for(ir) = text(@escapes_of.arena_of(ir))

    # Returns `value`. A function that releases its `scratch` goes to its
    # exit with it in `err`, so that the release is written once.
    def leave(out, value)
      value = text(value) if value.is_a?(String)
      return out.statement('return ', value, ';') unless @releases

      out.statement('err = ', value, ';') unless value.flat == 'err'
      out.line('goto leave;')
      @left = true
    end

    # The exit of a function that went to it, where it releases its `scratch`.
    def exit_label(out)
      return unless @left

      out.lines.pop if out.lines.last == "#{out.indent_text}goto leave;"
      out.label('leave')
      out.line('return ink_compiler_leave(scratch, scratch_mark, err);')
    end

    # Empties `object` of `clear`, after the objects `contents` that its items
    # have.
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
      out.indented { leave(out, 'err') }
      out.line('}')
    end
  end
end
