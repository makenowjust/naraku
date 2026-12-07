# frozen_string_literal: true

require_relative 'c_code'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The functions of the arrays of the calls of the C API for `CHeader`: the
  # pointers to the bytes of a String from an index, the arrays of a capacity
  # into which a function writes, the copies of the arrays of C, the arrays
  # that read the elements of C in place, and the arrays of `nk_ranges_t` and
  # `nk_strings_t`.
  module CApiArrays
    include CCode

    private

    # The types of the values of the C API in the function that are not of
    # its locals (the arrays of a call, made into a temporary variable).
    def c_api_types(function)
      found = []
      IR.walk(function.body) do |ir|
        case ir
        when IR::CCall then found.concat(ir.results)
        when IR::CArrayField then found << ir.type
        end
      end
      found
    end

    # The functions of the array `type` that the calls of the C API use
    # (`used`, their names).
    def c_api_array_functions(out, type, used)
      array_at(out, type) if used.include?(:at)
      array_new_capacity(out, type) if used.include?(:new_capacity)
      array_from(out, type) if used.include?(:from)
      array_view(out, type) if used.include?(:view)
      array_of_ranges(out, type) if used.include?(:of_ranges)
      array_of_strings(out, type) if used.include?(:of_strings)
    end

    # The functions of the arrays that a call of the C API uses (of the
    # pointers to the bytes of a String from an index, and of its outputs),
    # or a fixed array of a struct.
    def c_api_functions(ir, used)
      return used[ir.type] << :from if ir.is_a?(IR::CArrayField)

      bytes = Types.storage(Types::STRING)
      ir.function.inputs.zip(ir.args).each do |input, arg|
        used[bytes] << :at if %i[bytes_end pbuf].include?(input.kind) || arg.is_a?(IR::ByteView)
      end
      ir.function.outputs.each do |output|
        type = Types.storage(output.type)
        case output.kind
        when :capped then used[type] << :new_capacity
        when :fixed then used[type] << :from
        when :view then used[type] << :view
        when :ranges then used[type] << :of_ranges
        when :strings
          used[type] << :of_strings
          used[type.elem] << :from
        end
      end
    end

    # The pointer to the item `index` of an array, at most its length (where
    # the bytes given to a function of the C API begin or end).
    def array_at(out, type)
      elem = Types.c_value(type.elem)
      out.line
      out.doc(['The pointer to the item `index` of `array` (at most its length): its items, which are `NULL` in an empty',
               'array, plus `index`.'])
      out.line("static inline const #{elem}* #{array_fn(type, :at)}(const #{type.c}* array, size_t index) {")
      out.indented do
        out.line('INK_ASSERT(index <= array->len);')
        out.line('return index == 0 ? array->items : array->items + index;')
      end
      out.line('}')
    end

    # An empty array with room for `cap` items, for an output of a function
    # of the C API with a capacity.
    def array_new_capacity(out, type)
      elem = Types.c_value(type.elem)
      out.line
      out.doc(['Makes an empty array with room for `cap` items (none for 0), into which a function of the C API writes.'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text('size_t cap'), text("#{type.c}** out_array")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :new_capacity), params), ' {')
      out.indented do
        out.line("nk_error_t err = #{array_fn(type, :new)}(compiler, arena, out_array);")
        return_on_error(out)
        out.line('if (cap > 0) {')
        out.indented do
          out.line('void* items = NULL;')
          call_line(out, 'err = ', 'ink_compiler_alloc_items', ['compiler', 'arena', '&items', '&(*out_array)->cap', 'cap', "sizeof(#{elem})"])
          return_on_error(out)
          out.line("(*out_array)->items = (#{elem}*)items;")
        end
        out.line('}')
        out.line('return NK_SUCCESS;')
      end
      out.line('}')
    end

    # A new array of copies of the items of an array of C.
    def array_from(out, type)
      elem = Types.c_value(type.elem)
      out.line
      out.doc(['Makes a new array of the `len` items at `items` (copies of them).'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text("const #{elem}* items"), text('size_t len'), text("#{type.c}** out_array")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :from), params), ' {')
      out.indented do
        out.line("nk_error_t err = #{array_fn(type, :new)}(compiler, arena, out_array);")
        return_on_error(out)
        out.line('if (len > 0) {')
        out.indented do
          out.line('void* copied = NULL;')
          call_line(out, 'err = ', 'ink_compiler_alloc_items', ['compiler', 'arena', '&copied', '&(*out_array)->cap', 'len', "sizeof(#{elem})"])
          return_on_error(out)
          out.line("(*out_array)->items = (#{elem}*)copied;")
          call_line(out, '', 'memcpy', ['copied', 'items', "len * sizeof(#{elem})"])
          out.line('(*out_array)->len = len;')
        end
        out.line('}')
        out.line('return NK_SUCCESS;')
      end
      out.line('}')
    end

    # An array of the items of an array of C, read in place: the items stay
    # those of C, which the translated methods do not write.
    def array_view(out, type)
      elem = Types.c_value(type.elem)
      out.line
      out.doc(['Makes a new array of the `len` items at `items`, not copied: its items are those of C, which are not',
               'written.'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text("const #{elem}* items"), text('size_t len'), text("#{type.c}** out_array")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :view), params), ' {')
      out.indented do
        out.line("nk_error_t err = #{array_fn(type, :new)}(compiler, arena, out_array);")
        return_on_error(out)
        out.line("(*out_array)->items = (#{elem}*)items;")
        out.line('(*out_array)->len = len;')
        out.line('(*out_array)->cap = len;')
        out.line('return NK_SUCCESS;')
      end
      out.line('}')
    end

    # The ranges of `nk_ranges_t` as an array of tuples.
    def array_of_ranges(out, type)
      elem = Types.c_value(type.elem)
      out.line
      out.doc(['Makes a new array of the ranges of `ranges`, from `intervals[2 * i]` to `intervals[2 * i + 1]`.'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text('nk_ranges_t ranges'), text("#{type.c}** out_array")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :of_ranges), params), ' {')
      out.indented do
        out.line("nk_error_t err = #{array_fn(type, :new)}(compiler, arena, out_array);")
        return_on_error(out)
        out.line('if (ranges.len > 0) {')
        out.indented do
          out.line('void* items = NULL;')
          call_line(out, 'err = ', 'ink_compiler_alloc_items',
                    ['compiler', 'arena', '&items', '&(*out_array)->cap', 'ranges.len', "sizeof(#{elem})"])
          return_on_error(out)
          out.line("(*out_array)->items = (#{elem}*)items;")
        end
        out.line('}')
        out.line('for (size_t i = 0; i < ranges.len; i++) {')
        out.indented do
          out.line("(*out_array)->items[i] = (#{elem}){.first = ranges.intervals[i * 2], .last = ranges.intervals[(i * 2) + 1]};")
        end
        out.line('}')
        out.line('(*out_array)->len = ranges.len;')
        out.line('return NK_SUCCESS;')
      end
      out.line('}')
    end

    # The strings of `nk_strings_t` as an array of arrays of codes.
    def array_of_strings(out, type)
      codes = type.elem
      out.line
      out.doc(['Makes a new array of the strings of `strings`, each an array of its codes.'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text('nk_strings_t strings'), text("#{type.c}** out_array")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :of_strings), params), ' {')
      out.indented do
        out.line("nk_error_t err = #{array_fn(type, :new)}(compiler, arena, out_array);")
        out.line('for (size_t i = 0; err == NK_SUCCESS && i < strings.size; i += 1 + strings.data[i]) {')
        out.indented do
          out.line("#{codes.c}* string = NULL;")
          call_line(out, 'err = ', array_fn(codes, :from), ['compiler', 'arena', '&strings.data[i + 1]', 'strings.data[i]', '&string'])
          out.line('if (err == NK_SUCCESS) {')
          out.indented { call_line(out, 'err = ', array_fn(type, :push), ['compiler', 'arena', '*out_array', 'string']) }
          out.line('}')
        end
        out.line('}')
        out.line('return err;')
      end
      out.line('}')
    end
  end
end
