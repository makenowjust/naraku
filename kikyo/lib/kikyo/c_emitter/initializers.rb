# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Initializers
      include CCode

      private

      # Save both operands before evaluating the initializer. It can
      # mutate the receiver, including moving the backing storage.
      def array_cache_into(lvalue, ir)
        array = save_value('array', ir.array.type, value(ir.array))
        if ir.field?
          slot = "#{array}->#{ir.index.name}"
          @out.line("if (!#{slot}) {")
          @out.indented { into(slot, ir.value) }
          @out.line('}')
          @out.line("#{lvalue} = #{slot};") if lvalue
          return
        end
        index = save_value('index', Types::USIZE, value(ir.index))
        @out.line("if (#{index} > #{array}->len) abort();") unless ir.array.type.elem.is_a?(Types::Optional)
        slot = "#{array}->items[#{index}]"
        @out.line("if (#{index} >= #{array}->len || !#{slot}) {")
        @out.indented do
          item = save_value('item', ir.type, value(ir.value))
          @out.line("while (#{index} >= #{array}->len) {")
          @out.indented do
            call_statement(Call.new(array_fn(ir.array.type, :push), [text(ctx), arena_for(ir), text(array), text('NULL')]))
          end
          @out.line('}')
          @out.line("#{slot} = #{item};")
        end
        @out.line('}')
        @out.line("#{lvalue} = #{slot};") if lvalue
      end

      def identity_cache_into(lvalue, ir)
        type = ir.map.type
        map = save_value('map', type, value(ir.map))
        key = save_value('key', type.key, value(ir.key))
        index = temp_name('index')
        @out.line("size_t #{index} = #{array_fn(type, :index)}(#{map}, #{key});")
        @out.line("if (#{index} == #{map}->len) {")
        @out.indented do
          item = value(ir.value)
          call = Call.new(array_fn(type, :put), [text(ctx), arena_for(ir), text(map), text(key), item])
          @out.statement(lvalue ? "#{index} = " : '', call, ';')
        end
        @out.line('}')
        @out.line("#{lvalue} = #{map}->items[#{index}];") if lvalue
      end

      def cache_into(lvalue, ir)
        return identity_cache_into(lvalue, ir) if ir.map.type.is_a?(Types::CompareByIdentity)

        map = stable(value(ir.map), ir.map.type, 'map')
        key = stable(value(ir.key), ir.key.type, 'key')
        index = temp_name('index')
        hash = temp_name('hash')
        @out.line("uint64_t #{hash};")
        @out.statement("size_t #{index} = ", Call.new(array_fn(ir.map.type, :find), [map, key, text("&#{hash}")]), ';')
        len = "#{deref(map)}len"
        slot = "#{deref(map)}entries[#{index}].value"
        condition = lvalue ? "#{index} < #{len}" : "#{index} == #{len}"
        if ir.type.is_a?(Types::Optional)
          condition += lvalue ? ' && ' : ' || '
          condition += presence_test(text(slot), ir.type, lvalue).flat
        end
        @out.line("if (#{condition}) {")
        if lvalue
          @out.indented { @out.line("#{lvalue} = #{slot};") }
          @out.line('} else {')
        end
        @out.indented do
          if lvalue && key.flat != lvalue
            into(lvalue, ir.value)
            result = text(lvalue)
          elsif lvalue
            # Preserve the old key until the entry has been inserted.
            result = text(save_value('item', ir.type, value(ir.value)))
          else
            result = value(ir.value)
          end
          call_statement(Call.new(array_fn(ir.map.type, :put_with_hash), [text(ctx), arena_for(ir), map, key, text(hash), result]))
          @out.line("#{lvalue} = #{result.flat};") if lvalue && key.flat == lvalue
        end
        @out.line('}')
      end

      def array_literal_into(lvalue, ir)
        @out.statement("#{lvalue} = ", Call.new(array_fn(ir.type, :new), [text(ctx), arena_for(ir)]), ';')
        array_literal_items(text(lvalue), ir)
      end

      # The items of an array literal, in `array`, an empty array, at once.
      def array_literal_items(array, ir)
        return if ir.elements.empty?

        # Room for 2 at least, as `context_grow` would make.
        cap = [ir.elements.size, 2].max
        call_statement(Call.new(array_fn(ir.type, :reserve), [text(ctx), arena_for(ir), array, text(cap.to_s)]))
        ir.elements.each do |item|
          item_c = value(item)
          call_statement(Call.new(array_fn(ir.type, :push), [text(ctx), arena_for(ir), array, item_c]))
        end
      end

      def constructor_args(ir)
        last = ir.args.last
        return call_args(ir.init, ir.args) unless last.is_a?(IR::Member) && last.node.is_a?(Prism::SplatNode) && last.base.is_a?(IR::Call)

        # Snapshot preceding arguments before the tuple producer can mutate
        # their fields. Project every splatted member from the same result.
        tuple = last.base
        start = ir.args.size - tuple.type.fields.size
        args = ir.args.take(start).map.with_index do |arg, i|
          name = save_value('arg', arg.type, value(arg))
          text("#{'&' if ir.init.pointer_params[i]}#{name}")
        end
        name = save_value('tuple', tuple.type, value(tuple))
        tuple.type.fields.each_with_index do |field, i|
          args << text("#{'&' if ir.init.pointer_params[start + i]}#{name}.#{field}")
        end
        args
      end

      def new_instance_into(lvalue, ir)
        type = ir.type
        alloc = cast_call(c_value(type), runtime.function(:alloc), [text(ctx), arena_for(ir), text("sizeof(#{c_type(type)})")])
        @out.statement("#{c_value(type)} #{lvalue} = ", alloc, ';')
        @out.line("*#{lvalue} = (#{c_type(type)}){0};")
        if type.klass.kind == :reference_tuple
          type.klass.indexed_fields.zip(ir.args) { |field, item| into("#{lvalue}->#{field}", item) }
          return
        end
        return unless ir.init

        args = [*(ir.init.fallible ? [text(ctx), arena_for(ir)] : thrown_to(ir.init)), text(lvalue), *constructor_args(ir)]
        call_statement(Call.new(ir.init.c_name, args))
      end

      def sorted_copy_into(lvalue, ir)
        type = ir.type
        @out.statement("#{lvalue} = ", Call.new(array_fn(type, :dup), [text(ctx), arena_for(ir), value(ir.array)]), ';')
        call_statement(sort_call(ir.block, arena_for(ir), text(lvalue)))
      end
    end
  end
end
