# frozen_string_literal: true

require_relative '../c_code'
require_relative '../ir'

module Kikyo
  class CHeader
    # The functions of the header that make an array of a known length or room
    # at once: for `map`, `Array.new(n) { ... }` and `ink_{T}_array_new_capacity`,
    # and frozen arrays, which are one object with their items.
    module SizedArrays
      include CCode

      # The new arrays that `freeze` copies into one object after they are made.
      FROZEN_COPIES = [IR::Uniq, IR::Flatten, IR::CArrayField].freeze

      private

      # The functions that each of `ir` and the expressions in it uses.
      def sized_functions(ir, used, frozen)
        case ir
        when IR::Freeze
          frozen[ir.array] = true
          name =
            case ir.array
            when IR::NewArray then nil
            when IR::ArrayLiteral, IR::MapArray, IR::BlockArray then :new_frozen
            when IR::Slice then :frozen_slice
            when IR::Concat then :frozen_concat
            when IR::FilledArray then :frozen_new_filled
            else :frozen_dup
            end
          used[Types.storage(ir.type)] << name if name
        when IR::MapArray, IR::BlockArray then used[Types.storage(ir.type)] << :sized unless frozen[ir]
        end
      end

      def sized_array_functions(out, type, used)
        array_sized(out, type) if used.include?(:sized)
        return unless used.any? { it == :new_frozen || it.start_with?('frozen_') }

        array_new_frozen(out, type)
        frozen_dup(out, type) if used.include?(:frozen_dup)
        frozen_slice(out, type) if used.include?(:frozen_slice)
        frozen_concat(out, type) if used.include?(:frozen_concat)
        frozen_new_filled(out, type) if used.include?(:frozen_new_filled)
      end

      def head(out, type, name, params, result = "#{type.c}*")
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), *params.map { text(it) }]
        out.function_head("static inline #{result}", Call.new(array_fn(type, name), params), ' {')
      end

      def array_sized(out, type)
        out.line
        out.doc(['Makes `result` an array of `len` items, which the caller writes (`array.map { ... }`, `Array.new(len) { ... }`).'])
        head(out, type, :init_sized, ["#{type.c}* result", 'size_t len'], 'void')
        out.indented do
          out.line("*result = (#{type.c}){NULL, 0, 0};")
          out.line('if (len > 0) {')
          out.indented { alloc_items(out, Types.c_value(type.elem), 'len') }
          out.line('}')
          out.line('result->len = len;')
        end
        out.line('}')
        out.line
        out.doc(['Makes an array of `len` items, which the caller writes (`array.map { ... }`, `Array.new(len) { ... }`).'])
        head(out, type, :new_sized, ['size_t len'])
        out.indented do
          cast_line(out, "#{type.c}* result = ", "#{type.c}*", 'ink_compiler_alloc', %W[compiler arena sizeof(#{type.c})])
          call_line(out, '', array_fn(type, :init_sized), %w[compiler arena result len])
          out.line('return result;')
        end
        out.line('}')
      end

      def array_new_capacity(out, type)
        out.line
        out.doc(['Makes `result` an empty array with room for `cap` items.'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* result"), text('size_t cap')]
        out.function_head('static inline void', Call.new(array_fn(type, :init_capacity), params), ' {')
        out.indented do
          out.line("*result = (#{type.c}){NULL, 0, 0};")
          out.line('if (cap > 0) {')
          out.indented { alloc_items(out, Types.c_value(type.elem), 'cap') }
          out.line('}')
        end
        out.line('}')
        out.line
        out.doc(['Makes an empty array with room for `cap` items.'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text('size_t cap')]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :new_capacity), params), ' {')
        out.indented do
          cast_line(out, "#{type.c}* result = ", "#{type.c}*", 'ink_compiler_alloc', %W[compiler arena sizeof(#{type.c})])
          call_line(out, '', array_fn(type, :init_capacity), %w[compiler arena result cap])
          out.line('return result;')
        end
        out.line('}')
      end

      def array_new_frozen(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Makes a frozen array of `len` items, which the caller writes, in one object with them.'])
        head(out, type, :new_frozen, ['size_t len'])
        out.indented do
          out.line('if (len == 0) {')
          out.indented { call_line(out, 'return ', array_fn(type, :new), %w[compiler arena]) }
          out.line('}')
          out.line('void* items;')
          cast_line(out, "#{type.c}* result = ", "#{type.c}*", 'ink_compiler_alloc_with_items',
                    %W[compiler arena sizeof(#{type.c}) len sizeof(#{elem}) &items])
          out.line("*result = (#{type.c}){(#{elem}*)items, len, len};")
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_dup(out, type)
        out.line
        out.doc(['Makes a frozen copy of `array` (`array.dup.freeze`).'])
        head(out, type, :frozen_dup, ["const #{type.c}* array"])
        out.indented do
          call_line(out, "#{type.c}* result = ", array_fn(type, :new_frozen), %w[compiler arena array->len])
          copy_items(out, type, 'result->items', 'array->items', 'array->len')
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_slice(out, type)
        out.line
        out.doc(['Makes `array[start, length].freeze`, where `start` is at most the length of `array`.'])
        head(out, type, :frozen_slice, ["const #{type.c}* array", 'size_t start', 'size_t length'])
        out.indented do
          out.line('INK_ASSERT(start <= array->len);')
          out.line('size_t len = array->len - start < length ? array->len - start : length;')
          call_line(out, "#{type.c}* result = ", array_fn(type, :new_frozen), %w[compiler arena len])
          copy_items(out, type, 'result->items', 'array->items + start', 'len')
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_concat(out, type)
        out.line
        out.doc(['Makes `(left + right).freeze`.'])
        head(out, type, :frozen_concat, ["const #{type.c}* left", "const #{type.c}* right"])
        out.indented do
          out.line('if (right->len > SIZE_MAX - left->len) {')
          out.indented { out.line('ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);') }
          out.line('}')
          call_line(out, "#{type.c}* result = ", array_fn(type, :new_frozen), ['compiler', 'arena', 'left->len + right->len'])
          copy_items(out, type, 'result->items', 'left->items', 'left->len')
          copy_items(out, type, 'result->items + left->len', 'right->items', 'right->len')
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_new_filled(out, type)
        out.line
        out.doc(['Makes `Array.new(len, item).freeze`.'])
        head(out, type, :frozen_new_filled, ['size_t len', "#{Types.c_value(type.elem)} item"])
        out.indented do
          call_line(out, "#{type.c}* result = ", array_fn(type, :new_frozen), %w[compiler arena len])
          out.line('for (size_t i = 0; i < len; i++) {')
          out.indented { out.line('result->items[i] = item;') }
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def copy_items(out, type, to, from, len)
        out.line("if (#{len} > 0) {")
        out.indented { call_line(out, '', 'memcpy', [to, from, "#{len} * sizeof(#{Types.c_value(type.elem)})"]) }
        out.line('}')
      end
    end
  end
end
