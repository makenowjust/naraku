# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CHeader
    # The functions of the arrays of the calls of the C API.
    module ApiArrays
      include CCode

      private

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

      def c_api_array_functions(out, type, used)
        array_at(out, type) if used.include?(:at)
        array_from(out, type) if used.include?(:from)
        array_view(out, type) if used.include?(:view)
        array_of_strings(out, type) if used.include?(:of_strings)
      end

      def field_array_functions(ir, used, escapes)
        return used[Types.storage(ir.type)] << :from unless ir.view?

        used[Types.storage(ir.type)] << :view if escapes.kept?(ir)
      end

      def c_api_functions(ir, used)
        used[Types.storage(Types::STRING)] << :at if ir.args.any?(IR::ByteView)
        ir.function.outputs.each do |output|
          type = Types.storage(output.type)
          case output.kind
          when :capped then used[type] << :capacity
          when :fixed then used[type] << :from
          when :view, :list then used[type] << :view
          when :strings
            used[type] << :of_strings
            used[type.elem] << :from
          end
        end
      end

      def array_at(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['The pointer to the item `index` of `array`, where `index` is at most its length; `NULL` in an empty array.'])
        out.line("static inline const #{elem}* #{array_fn(type, :at)}(const #{c_type(type)}* array, size_t index) {")
        out.indented do
          out.line("#{runtime.assertion}(index <= array->len);")
          out.line('return index == 0 ? array->items : array->items + index;')
        end
        out.line('}')
      end

      # `len` items (1 or more) of `result`, an empty array.
      def alloc_items(out, elem, len)
        call = cast_call("#{elem}*", runtime.function(:alloc_items), %W[#{ctx} arena &result->cap #{len} sizeof(#{elem})])
        out.statement('result->items = ', call, ';')
      end

      def array_from(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Makes a new array of the `len` items at `items` (copies of them).'])
        params = [text(context_param), text(arena_param), text("const #{elem}* items"), text('size_t len')]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :from), params), ' {')
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new), %W[#{ctx} arena])
          out.line('if (len > 0) {')
          out.indented do
            alloc_items(out, elem, 'len')
            call_line(out, '', 'memcpy', ['result->items', 'items', "len * sizeof(#{elem})"])
            out.line('result->len = len;')
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_view(out, type)
        elem = c_value(type.elem)
        out.line
        out.doc(['Makes an array that shares the `len` items at `items`, which are not written.'])
        params = [text(context_param), text(arena_param), text("const #{elem}* items"), text('size_t len')]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :view), params), ' {')
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new), %W[#{ctx} arena])
          out.line("result->items = (#{elem}*)items;")
          out.line('result->len = len;')
          out.line('result->cap = len;')
          out.line('return result;')
        end
        out.line('}')
      end

      def array_of_strings(out, type)
        codes = type.elem
        out.line
        out.doc(['Makes a new array of the strings of `strings`, each an array of its codes.'])
        params = [text(context_param), text(arena_param), text("#{@program.project.bindings.strings} strings")]
        out.function_head("static inline #{c_type(type)}*", Call.new(array_fn(type, :of_strings), params), ' {')
        out.indented do
          call_line(out, "#{c_type(type)}* result = ", array_fn(type, :new), %W[#{ctx} arena])
          out.line('for (size_t i = 0; i < strings.size; i += 1 + strings.data[i]) {')
          out.indented do
            from = Call.new(array_fn(codes, :from), [ctx, 'arena', '&strings.data[i + 1]', 'strings.data[i]'].map { text(it) })
            out.statement("#{c_type(codes)}* string = ", from, ';')
            call_line(out, '', array_fn(type, :push), %W[#{ctx} arena result string])
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end
    end
  end
end
