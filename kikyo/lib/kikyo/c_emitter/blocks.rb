# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The C functions of the blocks of `sort_by`, `sort_by!` and
    # `bsearch_index`, each with the sort or the binary search that calls it.
    # The values that a block reads of its method are passed in a struct as the
    # context.
    module Blocks
      include CCode

      private

      def blocks_of(function)
        blocks = []
        IR.walk(function.body) { blocks << it if it.is_a?(IR::Block) }
        blocks
      end

      def block_function(out, function, block)
        start_function(out, function)
        name = @block_names[block]
        fields = context_fields(block)
        compare = block.body.is_a?(IR::SortKey)
        what = compare ? 'sort_by' : 'bsearch_index'
        unless fields.empty?
          out.line
          out.doc(["The values that the block of `#{what}` in `#{@method.name}` reads."])
          out.line('typedef struct {')
          out.indented { fields.each { |type, field| out.line("#{type} #{field};") } }
          out.line("} #{name}_context_t;")
        end
        out.line
        context = temp_name('context')
        item = item_pointer(block.elem)
        context_c = fields.empty? ? 'const void*' : "const #{name}_context_t*"
        if compare
          out.doc(["Compares two items by the key of the block of `sort_by` in `#{@method.name}`."])
          sides = [temp_name('left'), temp_name('right')]
          params = [*sides.map { "#{item} #{it}" }, "#{context_c} #{context}"]
          out.function_head('static inline int', Call.new(name, params.map { text(it) }), ' {')
        else
          out.doc(["Whether an item satisfies the condition of the block of `bsearch_index` in `#{@method.name}`."])
          sides = [temp_name('element')]
          params = ["#{item} #{sides[0]}", "#{context_c} #{context}"]
          out.function_head('static inline bool', Call.new(name, params.map { text(it) }), ' {')
        end
        out.indented do
          context_locals(fields, context, name)
          compare ? compare_body(block, *sides) : predicate_body(block, sides[0])
        end
        out.line('}')
        compare ? sort_function(out, block, name, context_c) : bsearch_function(out, block, name, context_c)
      end

      # The item that is a pointer is const, not what it points to.
      def item_pointer(elem) = Types.reference?(elem) ? "#{c_value(elem)} const*" : "const #{c_value(elem)}*"

      def sort_function(out, block, name, context_c)
        out.line
        unless runtime.sort_header
          item = c_value(block.elem)
          out.line("static void #{name}_sort(#{context_param}, #{arena_param}, #{item}* items, size_t len, #{context_c} context) {")
          out.indented do
            out.line("(void)#{ctx};")
            out.line('(void)arena;')
            out.line('for (size_t i = 1; i < len; i++) {')
            out.indented do
              out.line("#{item} value = items[i];")
              out.line('size_t j = i;')
              out.line("while (j && #{name}(&items[j - 1], &value, context) > 0) {")
              out.indented do
                out.line('items[j] = items[j - 1];')
                out.line('j--;')
              end
              out.line('}')
              out.line('items[j] = value;')
            end
            out.line('}')
          end
          out.line('}')
          return
        end

        out.line("#define #{runtime.prefix.upcase}_SORT_NAME #{name}_sort")
        out.line("#define #{runtime.prefix.upcase}_SORT_ITEM #{c_value(block.elem)}")
        out.line("#define #{runtime.prefix.upcase}_SORT_CONTEXT #{context_c}")
        out.line("#define #{runtime.prefix.upcase}_SORT_COMPARE #{name}")
        out.line("#include <#{runtime.sort_header}>")
      end

      def bsearch_function(out, block, name, context_c)
        out.line
        out.doc(['The index of the first of `items` that satisfies the block, or `len` if none does.'])
        params = ["#{item_pointer(block.elem)} items", 'size_t len', "#{context_c} context"]
        out.function_head('static inline size_t', Call.new("#{name}_index", params.map { text(it) }), ' {')
        out.indented do
          out.line('size_t low = 0;')
          out.line('size_t high = len;')
          out.line('while (low < high) {')
          out.indented do
            out.line('size_t middle = low + (high - low) / 2;')
            out.line("if (#{name}(&items[middle], context)) {")
            out.indented { out.line('high = middle;') }
            out.line('} else {')
            out.indented { out.line('low = middle + 1;') }
            out.line('}')
          end
          out.line('}')
          out.line('return low;')
        end
        out.line('}')
      end

      # The function gives the length of the array if no element is found.
      def bsearch_index(ir)
        array = stable(value(ir.array), ir.array.type, 'array')
        args = [text("#{deref(array)}items"), text("#{deref(array)}len"), text(block_context(ir.block))]
        call = Call.new("#{@block_names[ir.block]}_index", args)
        return call if ir.fallback.is_a?(IR::ArraySize) && same_place?(ir.fallback.array, ir.array)

        name = temp_name('index')
        @out.statement("size_t #{name} = ", call, ';')
        lines = @out.indented { @out.capture { @fallback = value(ir.fallback) } }
        @out.line("if (#{name} == #{deref(array)}len) {")
        @out.add(lines)
        @out.indented { @out.line("#{name} = #{@fallback.flat};") }
        @out.line('}')
        text(name)
      end

      def same_place?(a, b)
        case [a, b]
        in [IR::LocalRef, IR::LocalRef] then a.local.equal?(b.local)
        in [IR::FieldRef, IR::FieldRef] then a.field.name == b.field.name
        else false
        end
      end

      # Sorts the items of `array`, an expression that can be read twice, by the block.
      def sort_call(block, arena, array)
        context = block_context(block)
        Call.new("#{@block_names[block]}_sort", [text(ctx), arena, text("#{deref(array)}items"), text("#{deref(array)}len"), text(context)])
      end

      def context_fields(block)
        fields = block.captures.map { [c_value(it.type), it.c_name] }
        fields.unshift(["#{@method.namespace.c_struct}*", 'self']) if block_uses_self?(block)
        fields
      end

      def block_uses_self?(block)
        found = false
        IR.walk(block.body) do |ir|
          case ir
          when IR::FieldRef then found = true
          when IR::Call then found = true if ir.callee.instance? && ir.callee.uses_self && ir.receiver.nil?
          end
        end
        found
      end

      def block_context(block)
        fields = context_fields(block)
        return 'NULL' if fields.empty?

        name = temp_name('context')
        pointers = block.captures.filter_map { it.c_name if @pointer_locals[it] }
        values = fields.map { |_, field| ".#{field} = #{'*' if pointers.include?(field)}#{field}" }
        @out.line("#{@block_names[block]}_context_t #{name} = {#{values.join(', ')}};")
        "&#{name}"
      end

      def context_locals(fields, context, name)
        return @out.line("(void)#{context};") if fields.empty?

        captured = temp_name('captured')
        @out.line("const #{name}_context_t* #{captured} = #{context};")
        fields.each { |type, field| @out.line("#{type} #{field} = #{captured}->#{field};") }
      end

      def used_params(block)
        used = block.params.map { false }
        IR.walk(block.body) do |ir|
          next unless ir.is_a?(IR::LocalRef)

          block.params.each_with_index { |local, i| used[i] = true if local.equal?(ir.local) }
        end
        used
      end

      def element_params(block, pointer)
        used = used_params(block)
        return @out.line("(void)#{pointer};") if used.none?

        if block.params.size == 1
          local = block.params[0]
          return @out.line("const #{c_type(local.type)}* #{local.c_name} = #{pointer};") if @record_pointers[local]

          @out.line("#{c_value(local.type)} #{local.c_name} = *#{pointer};")
          return
        end
        block.params.each_with_index do |local, i|
          next unless used[i]

          @out.line("#{c_value(local.type)} #{local.c_name} = #{pointer}->#{block.elem.fields[i]};")
        end
      end

      def on_side(block, names)
        saved = block.params.map { it&.c_name }
        block.params.each_with_index { |local, i| local.c_name = names[i] if local }
        yield
      ensure
        block.params.each_with_index { |local, i| local.c_name = saved[i] if local }
      end

      def compare_body(block, left, right)
        sides = %w[left right].to_h { |side| [side, block.params.map { it && temp_name("#{it.c_name}_#{side}") }] }
        on_side(block, sides['left']) { element_params(block, left) }
        on_side(block, sides['right']) { element_params(block, right) }
        values = block.body.values
        values.each_with_index do |key, i|
          keys = sides.map do |side, names|
            on_side(block, names) do
              c = value(key)
              name = temp_name("key_#{side}")
              @out.statement("#{c_value(key.type)} #{name} = ", c, ';')
              name
            end
          end
          if Types.reference?(key.type)
            order = temp_name('order')
            @out.line("int #{order} = #{array_fn(Types.storage(key.type), :compare)}(#{keys[0]}, #{keys[1]});")
            @out.line(i == values.size - 1 ? "return #{order};" : "if (#{order} != 0) {")
            next if i == values.size - 1

            @out.indented { @out.line("return #{order};") }
            @out.line('}')
          elsif i == values.size - 1
            @out.line("return (#{keys[0]} > #{keys[1]}) - (#{keys[0]} < #{keys[1]});")
          else
            @out.line("if (#{keys[0]} != #{keys[1]}) {")
            @out.indented { @out.line("return #{keys[0]} < #{keys[1]} ? -1 : 1;") }
            @out.line('}')
          end
        end
      end

      def predicate_body(block, item)
        element_params(block, item)
        @out.statement('return ', value(block.body), ';')
      end
    end
  end
end
