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
            when IR::NewArray then used[Types.storage(ir.type)] << (ir.capacity ? :capacity : :empty)
            when IR::DupArray, IR::SortedCopy then used[Types.storage(ir.type)] << :dup
            when IR::FilledArray then used[Types.storage(ir.type)] << :new_filled
            when IR::ArrayLiteral then used[Types.storage(ir.type)] << :reserve
            when IR::Rotate then used[Types.storage(ir.array.type)] << :rotate
            when IR::Push then push_functions(ir, used)
            when IR::ArrayMutation
              used[Types.storage(ir.array.type)] << ir.operation
            when IR::Element
              used[Types.storage(ir.array.type)] << :get if ir.which == :index && ir.array.type.elem.is_a?(Types::Optional)
            when IR::Append then used[Types.storage(ir.string.type)] << :append
            # `include?` of elements compared by a function is written after that function.
            when IR::Contains then used[Types.storage(ir.array.type)] << :include if Types.scalar?(ir.array.type.elem)
            when IR::MinMax then min_max << [ir.op, ir.type]
            when IR::BitLength then bit_lengths << ir.type
            when IR::Concat then used[Types.storage(ir.type)] << :concat
            when IR::Slice then used[Types.storage(ir.type)] << ir.operation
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
        all_types.grep(Types::Lookup).each { |type| handler_table_new(out, type) if used[type].include?(:capacity) }
        all_types.grep(Types::Array).each do |type|
          array_new(out, type)
          array_push(out, type)
          array_get(out, type) if used[type].include?(:get)
          array_set(out, type) if used[type].include?(:set)
          array_rotate(out, type) if used[type].include?(:rotate)
          array_room_functions(out, type, used[type])
          array_dup(out, type) if used[type].include?(:dup)
          array_concat(out, type) if used[type].include?(:concat)
          array_append(out, type) if used[type].include?(:append)
          array_append(out, type, replace: true) if used[type].include?(:replace)
          array_slice(out, type) if used[type].include?(:slice)
          array_slice(out, type, remove: true) if used[type].include?(:remove_slice)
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

      def array_rotate(out, type)
        reverse = array_fn(type, :reverse_range)
        out.line
        out.line("static inline void #{reverse}(#{c_type(type)}* array, size_t lo, size_t hi) {")
        out.indented do
          out.line('while (lo < hi && lo < --hi) {')
          out.indented do
            out.line("#{c_value(type.elem)} tmp = array->items[lo];")
            out.line('array->items[lo++] = array->items[hi];')
            out.line('array->items[hi] = tmp;')
          end
          out.line('}')
        end
        out.line('}')
        out.line
        out.line("static inline #{c_type(type)}* #{array_fn(type, :rotate)}(#{c_type(type)}* array, int64_t count) {")
        out.indented do
          out.line('size_t len = array->len;')
          out.line('if (len < 2) return array;')
          out.line('size_t offset;')
          out.line('if ((uint64_t)count < len) offset = (size_t)count;')
          out.line('else offset = count < 0 ? len - (0 - (uint64_t)count) % len : (uint64_t)count % len;')
          out.line('if (offset == 0 || offset == len) return array;')
          out.line('if (offset == len - offset) {')
          out.indented do
            out.line('for (size_t i = 0; i < offset; ++i) {')
            out.indented do
              out.line("#{c_value(type.elem)} tmp = array->items[i];")
              out.line('array->items[i] = array->items[offset + i];')
              out.line('array->items[offset + i] = tmp;')
            end
            out.line('}')
            out.line('return array;')
          end
          out.line('}')
          out.line("#{reverse}(array, 0, offset);")
          out.line("#{reverse}(array, offset, len);")
          out.line("#{reverse}(array, 0, len);")
          out.line('return array;')
        end
        out.line('}')
      end

      def array_compare(out, type)
        out.line
        out.doc(['The order of `left` and `right` (`left <=> right`).'])
        out.line("static inline int #{array_fn(type, :compare)}(const #{c_type(type)}* left, const #{c_type(type)}* right) {")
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
        elem = c_value(type.elem)
        out.line
        out.doc(['The largest item of `array`, which is not empty (`array.max`).'])
        out.line("static inline #{elem} #{array_fn(type, :max)}(const #{c_type(type)}* array) {")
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

      def regroup_arrays(out, type)
        params = [text(context_param), text(arena_param), text("const #{c_type(type)}* array"), text('size_t width')]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :flatten), params), ' {')
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new), %W[#{ctx} arena])
          out.line("#{c_type(type.elem)}* row = NULL;")
          out.line('for (size_t i = 0; i < array->len; i++) {')
          out.indented do
            out.line('for (size_t j = 0; j < array->items[i]->len; j++) {')
            out.indented do
              out.line('if (!row || row->len == width) {')
              out.indented do
                call_line(out, 'row = ', array_fn(type.elem, :new), %W[#{ctx} arena])
                call_line(out, '', array_fn(type, :push), %W[#{ctx} arena result row])
              end
              out.line('}')
              call_line(out, '', array_fn(type.elem, :push), [ctx, 'arena', 'row', 'array->items[i]->items[j]'])
            end
            out.line('}')
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_flatten(out, type)
        return regroup_arrays(out, type) if type.elem.is_a?(Types::Array)

        flat = Types::Array.new(type.elem.types[0])
        out.line
        out.doc(['Makes an array of the fields of the items of `array`, in their order (`array.flatten`).'])
        params = [text(context_param), text(arena_param), text("const #{c_type(type)}* array")]
        out.function_head("static inline #{c_type(flat)}*", Call.new(array_fn(type, :flatten), params), ' {')
        fields = type.elem.fields
        out.indented do
          call_line(out, "#{c_type(flat)}* result = ", array_fn(flat, :new), %W[#{ctx} arena])
          out.line('if (array->len > 0) {')
          out.indented do
            out.line("if (array->len > SIZE_MAX / #{fields.size}) {")
            out.indented { out.line("#{runtime.context}_throw(#{ctx}, #{runtime.errors.memory});") }
            out.line('}')
            alloc_items(out, c_value(flat.elem), "array->len * #{fields.size}")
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

      def handler_table_new(out, type)
        array = c_type(type)
        index = c_value(type.index_type)
        elem = c_value(type.elem)
        params = [text(context_param), text(arena_param), text('size_t len')]
        out.function_head("static inline #{array}*", Call.new(array_fn(type, :new_capacity), params), ' {')
        out.indented do
          cast_line(out, "#{array}* a = ", "#{array}*", runtime.function(:alloc), %W[#{ctx} arena sizeof(#{array})])
          out.line("*a = (#{array}){.len = len};")
          out.line('size_t cap;')
          out.line("a->writable = #{runtime.function(:alloc_items)}(#{ctx}, arena, &cap, len, sizeof(#{index}));")
          out.line('a->indices = a->writable;')
          out.line("memset(a->writable, 0xff, len * sizeof(#{index}));")
          out.line("size_t slots = #{type.index_type.max};")
          out.line("a->items = #{runtime.function(:alloc_items)}(#{ctx}, arena, &cap, slots, sizeof(#{elem}));")
          out.line('a->capacity = slots;')
          out.line('return a;')
        end
        out.line('}')
      end

      def array_new(out, type)
        out.line
        out.doc(['Makes an empty array (`[]`).'])
        params = [text(context_param), text(arena_param)]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :new), params), ' {')
        out.indented do
          cast_line(out, "#{c_type(type)}* array = ", "#{c_type(type)}*", runtime.function(:alloc), %W[#{ctx} arena sizeof(#{c_type(type)})])
          out.line("*array = (#{c_type(type)}){0};")
          out.line('return array;')
        end
        out.line('}')
      end

      def array_get(out, type)
        out.line
        out.line("static inline #{c_value(type.elem)} #{array_fn(type, :get)}(const #{c_type(type)}* a, size_t i) {")
        out.line("  return i < a->len ? a->items[i] : #{c_nil(type.elem)};")
        out.line('}')
      end

      def array_set(out, type)
        elem = c_value(type.elem)
        out.line
        params = [text(context_param), text(arena_param), text("#{c_type(type)}* a"), text('size_t i'), text("#{elem} item")]
        out.function_head("static inline #{elem}", Call.new(array_fn(type, :set), params), ' {')
        limit = type.elem.is_a?(Types::Optional) ? 'i == SIZE_MAX' : 'i > a->len || i == SIZE_MAX'
        out.line("  if (#{limit}) #{runtime.context}_throw(#{ctx}, #{runtime.errors.memory});")
        out.line('  if (i >= a->cap) {')
        out.line('    void* items = a->items;')
        out.line("    #{runtime.function(:grow)}(#{ctx}, arena, &items, &a->cap, i + 1, sizeof(#{elem}));")
        out.line("    a->items = (#{elem}*)items;")
        out.line('  }')
        out.line("  while (a->len < i) a->items[a->len++] = #{c_nil(type.elem)};") if type.elem.is_a?(Types::Optional)
        out.line('  if (i == a->len) ++a->len;')
        out.line('  return a->items[i] = item;')
        out.line('}')
      end

      def array_push(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Adds `item` at the end of `array` (`array << item`).'])
        params = [text(context_param), text(arena_param), text("#{c_type(type)}* array"), text("#{elem} item")]
        out.function_head('static inline void', Call.new(array_fn(type, :push), params), ' {')
        out.indented do
          out.line('if (array->len == array->cap) {')
          out.indented do
            out.line('void* items = array->items;')
            call_line(out, '', runtime.function(:grow), [ctx, 'arena', '&items', '&array->cap', 'array->len + 1', "sizeof(#{elem})"])
            out.line("array->items = (#{elem}*)items;")
          end
          out.line('}')
          out.line('array->items[array->len++] = item;')
        end
        out.line('}')
      end

      def push_functions(ir, used)
        functions = used[Types.storage(ir.array.type)]
        functions << :room if IR.push_in_place?(ir)
        functions << :room_for if IR.push_chain(ir)
      end

      def array_room_functions(out, type, functions)
        array_room(out, type) if functions.include?(:room)
        array_room(out, type, many: true) if functions.include?(:room_for)
      end

      def array_room(out, type, many: false)
        elem = c_value(type.elem)
        out.line
        out.doc([many ? 'Makes room for `count` more items.' : 'Makes room for one more item at the end of `array`.'])
        params = [text(context_param), text(arena_param), text("#{c_type(type)}* array")]
        params << text('size_t count') if many
        out.function_head('static inline void', Call.new(array_fn(type, many ? :room_for : :room), params), ' {')
        out.indented do
          out.line("if (count > SIZE_MAX - array->len) #{runtime.function(:throw)}(#{ctx}, #{runtime.errors.memory});") if many
          out.line(many ? 'if (array->cap - array->len < count) {' : 'if (array->len == array->cap) {')
          out.indented do
            out.line('void* items = array->items;')
            call_line(out, '', runtime.function(:grow),
                      [ctx, 'arena', '&items', '&array->cap', many ? 'array->len + count' : 'array->len + 1', "sizeof(#{elem})"])
            out.line("array->items = (#{elem}*)items;")
          end
          out.line('}')
        end
        out.line('}')
      end

      def array_dup(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Makes a copy of `array` (`array.dup`).'])
        params = [text(context_param), text(arena_param), text("const #{c_type(type)}* array")]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :dup), params), ' {')
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new), %W[#{ctx} arena])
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

      def array_slice(out, type, remove: false)
        elem = c_value(type.elem)
        out.line
        param = "#{c_type(type)}* array"
        params = [text(context_param), text(arena_param), text(remove ? param : "const #{param}"), text('size_t start'), text('size_t length')]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, remove ? :remove_slice : :slice), params), ' {')
        out.indented do
          out.line(remove ? 'if (start > array->len) abort();' : "#{runtime.assertion}(start <= array->len);")
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new), %W[#{ctx} arena])
          out.line('size_t len = array->len - start < length ? array->len - start : length;')
          out.line('if (len > 0) {')
          out.indented do
            alloc_items(out, elem, 'len')
            call_line(out, '', 'memcpy', ['result->items', 'array->items + start', "len * sizeof(#{elem})"])
            out.line('result->len = len;')
            if remove
              out.line('array->len -= len;')
              out.line("memmove(array->items + start, array->items + start + len, (array->len - start) * sizeof(#{elem}));")
            end
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_concat(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Makes a new array of the items of `left` and then those of `right` (`left + right`).'])
        params = [text(context_param), text(arena_param), text("const #{c_type(type)}* left"), text("const #{c_type(type)}* right")]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :concat), params), ' {')
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new), %W[#{ctx} arena])
          out.line('if (right->len > SIZE_MAX - left->len) {')
          out.indented { out.line("#{runtime.context}_throw(#{ctx}, #{runtime.errors.memory});") }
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
        params = [text(context_param), text(arena_param), text("#{c_type(type)}* result"), text('size_t cap')]
        out.function_head('static inline void', Call.new(array_fn(type, :reserve), params), ' {')
        out.indented { alloc_items(out, c_value(type.elem), 'cap') }
        out.line('}')
      end

      def array_new_filled(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Makes `result` an array of `len` items, each `item` (`Array.new(len, item)`).'])
        params = [text(context_param), text(arena_param), text("#{c_type(type)}* result"), text('size_t len'),
                  text("#{elem} item")]
        out.function_head('static inline void', Call.new(array_fn(type, :fill), params), ' {')
        out.indented do
          out.line("*result = (#{c_type(type)}){0};")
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
        params = [text(context_param), text(arena_param), text('size_t len'), text("#{elem} item")]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :new_filled), params), ' {')
        out.indented do
          cast_line(out, "#{c_type(type)}* result = ", "#{c_type(type)}*", runtime.function(:alloc), %W[#{ctx} arena sizeof(#{c_type(type)})])
          call_line(out, '', array_fn(type, :fill), %W[#{ctx} arena result len item])
          out.line('return result;')
        end
        out.line('}')
      end

      def array_include(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Whether `array` has `item` (`array.include?(item)`).'])
        out.line("static inline bool #{array_fn(type, :include)}(const #{c_type(type)}* array, #{elem} item) {")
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
