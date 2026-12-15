# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CHeader
    module Arrays
      include CCode

      private

      def array_functions(out)
        used = Hash.new { |h, k| h[k] = [] }
        min_max = []
        bit_lengths = []
        flattened = []
        frozen = {}.compare_by_identity
        @functions.each do |function|
          IR.walk(function.body) do |ir|
            sized_functions(ir, used, frozen)
            next if frozen[ir] && SizedArrays::FROZEN_COPIES.none? { ir.is_a?(it) }

            case ir
            when IR::NewArray then used[Types.storage(ir.type)] << :capacity if ir.capacity
            when IR::DupArray, IR::SortedCopy then used[Types.storage(ir.type)] << :dup
            when IR::FilledArray then used[Types.storage(ir.type)] << :new_filled
            when IR::ArrayLiteral then used[Types.storage(ir.type)] << :reserve
            when IR::Push then used[Types.storage(ir.array.type)] << :room if IR.push_in_place?(ir)
            when IR::Append then used[Types.storage(ir.string.type)] << :append
            # `include?` of elements compared by a function is written after that function.
            when IR::Contains then used[Types.storage(ir.array.type)] << :include if Types.scalar?(ir.array.type.elem)
            when IR::MinMax then min_max << [ir.op, ir.type]
            when IR::BitLength then bit_lengths << ir.type
            when IR::Concat then used[Types.storage(ir.type)] << :concat
            when IR::Slice then used[Types.storage(ir.type)] << :slice
            when IR::SortKey then ir.values.select { Types.reference?(it.type) }.each { used[Types.storage(it.type)] << :compare }
            when IR::ArrayMax then used[Types.storage(ir.array.type)] << :max
            when IR::Flatten then flattened << Types.storage(ir.array.type)
            when IR::CCall then c_api_functions(ir, used)
            when IR::CArrayField then field_array_functions(ir, used, @escapes.fetch(function.decl))
            end
          end
        end
        min_max.uniq.sort_by { |op, type| [type.name, op] }.each { |op, type| min_max_function(out, op, type) }
        bit_lengths.uniq.sort_by(&:name).each { bit_length_function(out, it) }
        all_types.grep(Types::Array).each do |type|
          array_new(out, type)
          array_push(out, type)
          array_room(out, type) if used[type].include?(:room)
          array_dup(out, type) if used[type].include?(:dup)
          array_concat(out, type) if used[type].include?(:concat)
          array_append(out, type) if used[type].include?(:append)
          array_slice(out, type) if used[type].include?(:slice)
          array_reserve(out, type) if used[type].include?(:reserve)
          array_new_capacity(out, type) if used[type].include?(:capacity)
          array_new_filled(out, type) if used[type].include?(:new_filled)
          array_include(out, type) if used[type].include?(:include)
          array_compare(out, type) if used[type].include?(:compare)
          array_max(out, type) if used[type].include?(:max)
          c_api_array_functions(out, type, used[type])
          sized_array_functions(out, type, used[type])
        end
        flattened.uniq.each { array_flatten(out, it) }
      end

      def array_compare(out, type)
        out.line
        out.doc(['The order of `left` and `right` (`left <=> right`).'])
        out.line("static inline int #{array_fn(type, :compare)}(const #{type.c}* left, const #{type.c}* right) {")
        out.indented do
          out.line('size_t len = left->len < right->len ? left->len : right->len;')
          out.line('for (size_t i = 0; i < len; i++) {')
          out.indented do
            out.line('if (left->items[i] != right->items[i]) {')
            out.indented { out.line('return left->items[i] < right->items[i] ? -1 : 1;') }
            out.line('}')
          end
          out.line('}')
          out.line('return (left->len > right->len) - (left->len < right->len);')
        end
        out.line('}')
      end

      def array_max(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['The largest item of `array`, which is not empty (`array.max`).'])
        out.line("static inline #{elem} #{array_fn(type, :max)}(const #{type.c}* array) {")
        out.indented do
          out.line("#{elem} max = array->items[0];")
          out.line('for (size_t i = 1; i < array->len; i++) {')
          out.indented do
            out.line('if (array->items[i] > max) {')
            out.indented { out.line('max = array->items[i];') }
            out.line('}')
          end
          out.line('}')
          out.line('return max;')
        end
        out.line('}')
      end

      def array_flatten(out, type)
        flat = Types::Array.new(type.elem.types[0])
        out.line
        out.doc(['Makes an array of the fields of the items of `array`, in their order (`array.flatten`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("const #{type.c}* array")]
        out.function_head("static inline #{flat.c}*", Call.new(array_fn(type, :flatten), params), ' {')
        fields = type.elem.fields
        out.indented do
          call_line(out, "#{flat.c}* result = ", array_fn(flat, :new), %w[compiler arena])
          out.line('if (array->len > 0) {')
          out.indented do
            out.line("if (array->len > SIZE_MAX / #{fields.size}) {")
            out.indented { out.line('ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);') }
            out.line('}')
            alloc_items(out, Types.c_value(flat.elem), "array->len * #{fields.size}")
            out.line('for (size_t i = 0; i < array->len; i++) {')
            out.indented do
              fields.each { |field| out.line("result->items[result->len++] = array->items[i].#{field};") }
            end
            out.line('}')
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_new(out, type)
        out.line
        out.doc(['Makes an empty array (`[]`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena')]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :new), params), ' {')
        out.indented do
          cast_line(out, "#{type.c}* array = ", "#{type.c}*", 'ink_compiler_alloc', %W[compiler arena sizeof(#{type.c})])
          out.line("*array = (#{type.c}){NULL, 0, 0};")
          out.line('return array;')
        end
        out.line('}')
      end

      def array_push(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Adds `item` at the end of `array` (`array << item`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* array"), text("#{elem} item")]
        out.function_head('static inline void', Call.new(array_fn(type, :push), params), ' {')
        out.indented do
          out.line('if (array->len == array->cap) {')
          out.indented do
            out.line('void* items = array->items;')
            call_line(out, '', 'ink_compiler_grow', ['compiler', 'arena', '&items', '&array->cap', 'array->len + 1', "sizeof(#{elem})"])
            out.line("array->items = (#{elem}*)items;")
          end
          out.line('}')
          out.line('array->items[array->len++] = item;')
        end
        out.line('}')
      end

      def array_room(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Makes room for one more item at the end of `array`.'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* array")]
        out.function_head('static inline void', Call.new(array_fn(type, :room), params), ' {')
        out.indented do
          out.line('if (array->len == array->cap) {')
          out.indented do
            out.line('void* items = array->items;')
            call_line(out, '', 'ink_compiler_grow', ['compiler', 'arena', '&items', '&array->cap', 'array->len + 1', "sizeof(#{elem})"])
            out.line("array->items = (#{elem}*)items;")
          end
          out.line('}')
        end
        out.line('}')
      end

      def array_dup(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Makes a copy of `array` (`array.dup`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("const #{type.c}* array")]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :dup), params), ' {')
        out.indented do
          call_line(out, "#{type.c}* result = ", array_fn(type, :new), %w[compiler arena])
          out.line('if (array->len > 0) {')
          out.indented do
            alloc_items(out, elem, 'array->len')
            call_line(out, '', 'memcpy', ['result->items', 'array->items', "array->len * sizeof(#{elem})"])
            out.line('result->len = array->len;')
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_slice(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Makes `array[start, length]`, where `start` is at most the length of `array`.'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("const #{type.c}* array"), text('size_t start'), text('size_t length')]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :slice), params), ' {')
        out.indented do
          out.line('INK_ASSERT(start <= array->len);')
          call_line(out, "#{type.c}* result = ", array_fn(type, :new), %w[compiler arena])
          out.line('size_t len = array->len - start < length ? array->len - start : length;')
          out.line('if (len > 0) {')
          out.indented do
            alloc_items(out, elem, 'len')
            call_line(out, '', 'memcpy', ['result->items', 'array->items + start', "len * sizeof(#{elem})"])
            out.line('result->len = len;')
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_concat(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Makes a new array of the items of `left` and then those of `right` (`left + right`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("const #{type.c}* left"), text("const #{type.c}* right")]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :concat), params), ' {')
        out.indented do
          call_line(out, "#{type.c}* result = ", array_fn(type, :new), %w[compiler arena])
          out.line('if (right->len > SIZE_MAX - left->len) {')
          out.indented { out.line('ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);') }
          out.line('}')
          out.line('size_t len = left->len + right->len;')
          out.line('if (len > 0) {')
          out.indented do
            alloc_items(out, elem, 'len')
            out.line('if (left->len > 0) {')
            out.indented { call_line(out, '', 'memcpy', ['result->items', 'left->items', "left->len * sizeof(#{elem})"]) }
            out.line('}')
            out.line('if (right->len > 0) {')
            out.indented { call_line(out, '', 'memcpy', ['result->items + left->len', 'right->items', "right->len * sizeof(#{elem})"]) }
            out.line('}')
          end
          out.line('}')
          out.line('result->len = len;')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_reserve(out, type)
        out.line
        out.doc(['Makes room for `cap` items (1 or more) in `result`, an empty array.'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* result"), text('size_t cap')]
        out.function_head('static inline void', Call.new(array_fn(type, :reserve), params), ' {')
        out.indented { alloc_items(out, Types.c_value(type.elem), 'cap') }
        out.line('}')
      end

      def array_new_filled(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Makes `result` an array of `len` items, each `item` (`Array.new(len, item)`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* result"), text('size_t len'),
                  text("#{elem} item")]
        out.function_head('static inline void', Call.new(array_fn(type, :fill), params), ' {')
        out.indented do
          out.line("*result = (#{type.c}){NULL, 0, 0};")
          out.line('if (len > 0) {')
          out.indented { alloc_items(out, elem, 'len') }
          out.line('}')
          out.line('for (size_t i = 0; i < len; i++) {')
          out.indented { out.line('result->items[i] = item;') }
          out.line('}')
          out.line('result->len = len;')
        end
        out.line('}')
        out.line
        out.doc(['Makes an array of `len` items, each `item` (`Array.new(len, item)`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text('size_t len'), text("#{elem} item")]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :new_filled), params), ' {')
        out.indented do
          cast_line(out, "#{type.c}* result = ", "#{type.c}*", 'ink_compiler_alloc', %W[compiler arena sizeof(#{type.c})])
          call_line(out, '', array_fn(type, :fill), %w[compiler arena result len item])
          out.line('return result;')
        end
        out.line('}')
      end

      def array_include(out, type)
        elem = Types.c_value(type.elem)
        out.line
        out.doc(['Whether `array` has `item` (`array.include?(item)`).'])
        out.line("static inline bool #{array_fn(type, :include)}(const #{type.c}* array, #{elem} item) {")
        out.indented do
          out.line('for (size_t i = 0; i < array->len; i++) {')
          out.indented do
            out.line('if (array->items[i] == item) {')
            out.indented { out.line('return true;') }
            out.line('}')
          end
          out.line('}')
          out.line('return false;')
        end
        out.line('}')
      end
    end
  end
end
