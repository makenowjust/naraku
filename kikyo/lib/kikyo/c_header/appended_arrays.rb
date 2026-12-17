# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CHeader
    # The function of the header that adds the items of an array at the end of
    # another for `Array#concat` and `String#<<`.
    module AppendedArrays
      include CCode

      private

      def array_append(out, type, replace: false)
        elem = c_value(type.elem)
        out.line
        out.doc(['Adds the items of `other` at the end of `array`.']) unless replace
        params = [text(context_param), text(arena_param), text("#{c_type(type)}* array"), text("const #{c_type(type)}* other")]
        out.function_head('static inline void', Call.new(array_fn(type, replace ? :replace : :append), params), ' {')
        out.indented do
          if replace
            out.line('if (array == other) return;')
            out.line('array->len = 0;')
          end
          out.line('size_t len = other->len;')
          out.line('if (len == 0) {')
          out.indented { out.line('return;') }
          out.line('}')
          out.line('if (len > SIZE_MAX - array->len) {')
          out.indented { out.line("#{runtime.context}_throw(#{ctx}, #{runtime.errors.memory});") }
          out.line('}')
          out.line('if (array->cap - array->len < len) {')
          out.indented do
            out.line('void* items = array->items;')
            call_line(out, '', runtime.function(:grow), [ctx, 'arena', '&items', '&array->cap', 'array->len + len', "sizeof(#{elem})"])
            out.line("array->items = (#{elem}*)items;")
          end
          out.line('}')
          out.comment(['`other` may be `array`, whose items have moved.'])
          call_line(out, '', 'memcpy', ['array->items + array->len', 'other->items', "len * sizeof(#{elem})"])
          out.line('array->len += len;')
        end
        out.line('}')
      end
    end
  end
end
