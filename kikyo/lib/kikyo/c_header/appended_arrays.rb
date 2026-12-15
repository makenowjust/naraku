# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CHeader
    # The function of the header that adds the items of an array at the end of
    # another: `string << other` of Strings.
    module AppendedArrays
      include CCode

      private

      def array_append(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Adds the items of `other` at the end of `array` (`array << other` of Strings).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* array"), text("const #{type.c}* other")]
        out.function_head('static inline void', Call.new(array_fn(type, :append), params), ' {')
        out.indented do
          out.line('size_t len = other->len;')
          out.line('if (len == 0) {')
          out.indented { out.line('return;') }
          out.line('}')
          out.line('if (len > SIZE_MAX - array->len) {')
          out.indented { out.line('ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);') }
          out.line('}')
          out.line('if (array->cap - array->len < len) {')
          out.indented do
            out.line('void* items = array->items;')
            call_line(out, '', 'ink_compiler_grow', ['compiler', 'arena', '&items', '&array->cap', 'array->len + len', "sizeof(#{elem})"])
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
