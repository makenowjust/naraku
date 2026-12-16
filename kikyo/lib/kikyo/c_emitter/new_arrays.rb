# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The C of `map`, `Array.new(n) { ... }` and `freeze`, which make an array
    # of a known length at once.
    module NewArrays
      include CCode

      private

      # Declares `name` with the array of `ir`, a `MapArray`, a `BlockArray` or
      # a `Freeze`.
      def new_array_into(name, ir)
        return frozen_into(name, ir) if ir.is_a?(IR::Freeze)

        block_array_into(ir) do |len|
          call = Call.new(array_fn(Types.storage(ir.type), :new_sized), [text(ctx), arena_for(ir), len])
          @out.statement("#{c_value(ir.type)} #{name} = ", call, ';')
          "#{name}->"
        end
      end

      # The array of `ir` in `place`, the struct of an embedded array.
      def block_array_embedded(place, ir)
        block_array_into(ir) do |len|
          call_statement(Call.new(array_fn(Types.storage(ir.type), :init_sized), [text(ctx), arena_for(ir), Address.new(place), len]))
          "#{place}."
        end
      end

      # Writes the items of `map` or `Array.new(n) { ... }` into the array that
      # the block makes of the length, and gives the start of its members.
      def block_array_into(ir)
        if ir.is_a?(IR::MapArray)
          source = loop_array(ir.array)
          array = yield text("#{source}len")
        else
          array = yield value(ir.size)
        end
        index = (ir.is_a?(IR::BlockArray) && !ir.sequence && ir.index&.c_name) || fresh_index
        @loop_indices.push(index)
        @out.line("for (size_t #{index} = 0; #{index} < #{array}len; #{index}++) {")
        @out.indented do
          sequence_parameter(ir, index) unless source
          element_lines(ir.array.type.elem, ir.params, "#{source}items[#{index}]") if source
          block(ir.body, @placement.id_of(ir.body))
          into("#{array}items[#{index}]", ir.value, direct: false)
        end
        @out.line('}')
        @loop_indices.pop
      end

      def frozen_into(name, ir)
        inner = ir.array
        type = Types.storage(ir.type)
        declare = "#{c_value(type)} #{name} = "
        args = [text(ctx), arena_for(inner)]
        case inner
        when IR::MapArray, IR::BlockArray
          block_array_into(inner) do |len|
            @out.statement(declare, Call.new(array_fn(type, :new_frozen), [*args, len]), ';')
            "#{name}->"
          end
        when IR::ArrayLiteral
          @out.statement(declare, Call.new(array_fn(type, :new_frozen), [*args, text(inner.elements.size.to_s)]), ';')
          inner.elements.each_with_index { |item, i| into("#{name}->items[#{i}]", item, direct: false) }
        when IR::SortedCopy
          @out.statement(declare, Call.new(array_fn(type, :frozen_dup), [*args, value(inner.array)]), ';')
          call_statement(sort_call(inner.block, arena_for(inner), text(name)))
        else
          call =
            case inner
            when IR::NewArray then Call.new(array_fn(type, :new), args)
            when IR::DupArray then Call.new(array_fn(type, :frozen_dup), [*args, value(inner.array)])
            when IR::Slice then Call.new(array_fn(type, :frozen_slice), [*args, value(inner.array), value(inner.start), value(inner.length)])
            when IR::Concat then Call.new(array_fn(type, :frozen_concat), [*args, value(inner.left), value(inner.right)])
            when IR::FilledArray then Call.new(array_fn(type, :frozen_new_filled), [*args, value(inner.size), value(inner.value)])
            else Call.new(array_fn(type, :frozen_dup), [*args, value(inner)])
            end
          @out.statement(declare, call, ';')
        end
      end
    end
  end
end
