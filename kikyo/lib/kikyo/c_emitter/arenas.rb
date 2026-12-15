# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The arenas of the places of a function for `CEmitter`, the release of
    # its `scratch` at its exit, and its `clear`s.
    module Arenas
      include CCode

      private

      # The C of the arena of the place `ir`: `arena` or `scratch`.
      def arena_for(ir) = text(@escapes_of.arena_of(ir))

      # Returns `value`, or nothing if it is nil. A function that releases its
      # `scratch` goes to its exit with it in `returned`, so that the release is
      # written once.
      def leave(out, value)
        value = text(value) if value.is_a?(String)
        unless @releases
          return value ? out.statement('return ', value, ';') : out.line('return;')
        end

        out.statement('returned = ', value, ';') if value
        out.line('goto leave;')
        @gotos += 1
      end

      # The mark of `scratch` at the start of a function that releases it. A
      # method that may run before a `rescue` has it in a frame, which an error
      # that leaves the method releases.
      def enter_scratch(out)
        if @method.rescued
          out.line("#{runtime.context}_frame_t scratch_frame;")
          out.line("#{runtime.context}_enter(#{ctx}, &scratch_frame, scratch);")
        else
          out.line("#{runtime.arena}_mark_t scratch_mark = #{runtime.arena}_mark(scratch);")
        end
        type = @method.return_type
        out.line("#{c_value(type)} returned = #{c_zero(type)};") unless type == Types::VOID
      end

      # The release of `scratch` at the end of a function that releases it.
      def exit_label(out)
        return unless @releases

        if out.lines.last == "#{out.indent_text}goto leave;"
          out.lines.pop
          @gotos -= 1
        end
        out.label('leave') if @gotos.positive?
        if @method.rescued
          out.line("#{runtime.context}_leave(#{ctx}, &scratch_frame);")
        else
          out.line("#{runtime.arena}_release(scratch, scratch_mark);")
        end
        out.line('return returned;') unless @method.return_type == Types::VOID
      end

      # Empties `object` of `clear`, after the objects `contents` that its items
      # have.
      def clear_object(object, type, contents)
        optional = type.is_a?(Types::Optional)
        type = Types.storage(optional ? type.inner : type)
        if optional
          @out.line("if (#{object.flat} != NULL) {")
          @out.indented { clear_object(object, type, contents) }
          @out.line('}')
          return
        end
        contents.group_by(&:key).each do |key, group|
          index = fresh_index
          @loop_indices.push(index)
          @out.line("for (size_t #{index} = 0; #{index} < #{deref(object)}len; #{index}++) {")
          @out.indented do
            item = "#{deref(object)}#{type.is_a?(Types::Array) ? 'items' : 'entries'}[#{index}]"
            item = "#{item}.#{key == :keys ? 'key' : 'value'}" if type.is_a?(Types::Map)
            group.each { clear_object(text(it.field ? "#{item}.#{it.field}" : item), it.type, it.contents) }
          end
          @out.line('}')
          @loop_indices.pop
        end
        @out.line("#{array_fn(type, :clear)}(#{ctx}, #{object.flat});")
      end
    end
  end
end
