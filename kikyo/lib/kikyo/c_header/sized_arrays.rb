# frozen_string_literal: true

require_relative '../c_code'
require_relative '../ir'

module Kikyo
  class CHeader
    # The functions of the header that make an array of a known length or room
    # at once: for `map`, `Array.new(n) { ... }` and `{prefix}_{T}_array_new_capacity`,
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

      def head(out, type, name, params, result = "#{c_type(type)}*")
        params = [text(context_param), text(arena_param), *params.map { text(it) }]
        out.function_head("static inline #{result}", Call.new(array_fn(type, name), params), ' {')
      end

      def array_sized(out, type)
        out.line
        out.doc(['Makes `result` an array of `len` items, which the caller writes (`array.map { ... }`, `Array.new(len) { ... }`).'])
        head(out, type, :init_sized, ["#{c_type(type)}* result", 'size_t len'], 'void')
        out.indented do
          out.line("*result = (#{c_type(type)}){NULL, 0, 0};")
          out.line('if (len > 0) {')
          out.indented { alloc_items(out, c_value(type.elem), 'len') }
          out.line('}')
          out.line('result->len = len;')
        end
        out.line('}')
        out.line
        out.doc(['Makes an array of `len` items, which the caller writes (`array.map { ... }`, `Array.new(len) { ... }`).'])
        head(out, type, :new_sized, ['size_t len'])
        out.indented do
          cast_line(out, "#{c_type(type)}* result = ", "#{c_type(type)}*", runtime.function(:alloc), %W[#{ctx} arena sizeof(#{c_type(type)})])
          call_line(out, '', array_fn(type, :init_sized), %W[#{ctx} arena result len])
          out.line('return result;')
        end
        out.line('}')
      end

      def array_new_capacity(out, type)
        out.line
        out.doc(['Makes `result` an empty array with room for `cap` items.'])
        params = [text(context_param), text(arena_param), text("#{c_type(type)}* result"), text('size_t cap')]
        out.function_head('static inline void', Call.new(array_fn(type, :init_capacity), params), ' {')
        out.indented do
          out.line("*result = (#{c_type(type)}){NULL, 0, 0};")
          out.line('if (cap > 0) {')
          out.indented { alloc_items(out, c_value(type.elem), 'cap') }
          out.line('}')
        end
        out.line('}')
        out.line
        out.doc(['Makes an empty array with room for `cap` items.'])
        params = [text(context_param), text(arena_param), text('size_t cap')]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :new_capacity), params), ' {')
        out.indented do
          cast_line(out, "#{c_type(type)}* result = ", "#{c_type(type)}*", runtime.function(:alloc), %W[#{ctx} arena sizeof(#{c_type(type)})])
          call_line(out, '', array_fn(type, :init_capacity), %W[#{ctx} arena result cap])
          out.line('return result;')
        end
        out.line('}')
      end

      def array_new_frozen(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Makes a frozen array of `len` items, which the caller writes, in one object with them.'])
        head(out, type, :new_frozen, ['size_t len'])
        out.indented do
          out.line('if (len == 0) {')
          out.indented { call_line(out, 'return ', array_fn(type, :new), %W[#{ctx} arena]) }
          out.line('}')
          out.line('void* items;')
          cast_line(out, "#{c_type(type)}* result = ", "#{c_type(type)}*", runtime.function(:alloc_with_items),
                    %W[#{ctx} arena sizeof(#{c_type(type)}) len sizeof(#{elem}) &items])
          out.line("*result = (#{c_type(type)}){(#{elem}*)items, len, len};")
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_dup(out, type)
        out.line
        out.doc(['Makes a frozen copy of `array` (`array.dup.freeze`).'])
        head(out, type, :frozen_dup, ["const #{c_type(type)}* array"])
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new_frozen), %W[#{ctx} arena array->len])
          copy_items(out, type, 'result->items', 'array->items', 'array->len')
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_slice(out, type)
        out.line
        out.doc(['Makes `array[start, length].freeze`, where `start` is at most the length of `array`.'])
        head(out, type, :frozen_slice, ["const #{c_type(type)}* array", 'size_t start', 'size_t length'])
        out.indented do
          out.line("#{runtime.assertion}(start <= array->len);")
          out.line('size_t len = array->len - start < length ? array->len - start : length;')
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new_frozen), %W[#{ctx} arena len])
          copy_items(out, type, 'result->items', 'array->items + start', 'len')
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_concat(out, type)
        out.line
        out.doc(['Makes `(left + right).freeze`.'])
        head(out, type, :frozen_concat, ["const #{c_type(type)}* left", "const #{c_type(type)}* right"])
        out.indented do
          out.line('if (right->len > SIZE_MAX - left->len) {')
          out.indented { out.line("#{runtime.context}_throw(#{ctx}, #{runtime.errors.memory});") }
          out.line('}')
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new_frozen), [ctx, 'arena', 'left->len + right->len'])
          copy_items(out, type, 'result->items', 'left->items', 'left->len')
          copy_items(out, type, 'result->items + left->len', 'right->items', 'right->len')
          out.line('return result;')
        end
        out.line('}')
      end

      def frozen_new_filled(out, type)
        out.line
        out.doc(['Makes `Array.new(len, item).freeze`.'])
        head(out, type, :frozen_new_filled, ['size_t len', "#{c_value(type.elem)} item"])
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new_frozen), %W[#{ctx} arena len])
          out.line('for (size_t i = 0; i < len; i++) {')
          out.indented { out.line('result->items[i] = item;') }
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def copy_items(out, type, to, from, len)
        out.line("if (#{len} > 0) {")
        out.indented { call_line(out, '', 'memcpy', [to, from, "#{len} * sizeof(#{c_value(type.elem)})"]) }
        out.line('}')
      end
    end
  end
end
