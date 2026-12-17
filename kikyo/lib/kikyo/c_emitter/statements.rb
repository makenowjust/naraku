# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Statements
      include CCode

      private

      def statement(ir)
        comments(ir) if ir.node && !ir.is_a?(IR::Return)
        line_directive(@out, ir.node) if ir.node
        case ir
        when IR::Assign then assign(ir)
        when IR::SwapSlices
          array = save_value('array', ir.array.type, value(ir.array))
          check = Kikyo::Checks.for(ir)
          @out.line("if (#{array}->len < #{check.start + check.length}) abort();")
          i = fresh_index
          @out.line("for (size_t #{i} = 0; #{i} < #{ir.length}; #{i}++) {")
          @out.indented do
            a = "#{array}->items[#{ir.first} + #{i}]"
            b = "#{array}->items[#{ir.second} + #{i}]"
            tmp = temp_name('item')
            @out.line("#{c_value(ir.array.type.elem)} #{tmp} = #{a};")
            @out.line("#{a} = #{b};")
            @out.line("#{b} = #{tmp};")
          end
          @out.line('}')
        when IR::SliceStore then slice_store(ir)
        when IR::TupleStore then tuple_store(ir)
        when IR::MultiAssign then multi_assign(ir)
        when IR::Push then push_item(ir)
        when IR::Append
          string = value(ir.string)
          call_statement(Call.new(array_fn(Types.storage(ir.string.type), :append), [text(ctx), arena_for(ir), string, value(ir.value)]))
        when IR::Rotate then call_statement(rotate_call(ir))
        when IR::Drop then @out.line("#{deref(nonempty(ir))}len--;")
        when IR::Clear then clear_object(value(ir.target), ir.target.type, @escapes_of.clear_contents(ir))
        when IR::IndexedWrite
          call_statement(Call.new(array_fn(ir.array.type, :set), [value(ir.array), value(ir.index), value(ir.value)]))
        when IR::MapPut
          map = value(ir.map)
          key = value(ir.key)
          call_statement(Call.new(array_fn(ir.map.type, :put), [text(ctx), arena_for(ir), map, key, value(ir.value)]))
        when IR::SetAdd
          set = value(ir.set)
          call_statement(Call.new(array_fn(ir.set.type, :add), [text(ctx), arena_for(ir), set, value(ir.item)]))
        when IR::SetMerge then merge_into_set(ir)
        when IR::ArrayCache then array_cache_into(nil, ir)
        when IR::MapCache then cache_into(nil, ir)
        when IR::Perform then perform(ir.call)
        when IR::SortInPlace
          call_statement(sort_call(ir.block, text('arena'), stable(value(ir.array), ir.array.type, 'array')))
        when IR::If then if_statement(ir)
        when IR::Case then case_statement(ir)
        when IR::While then while_statement(ir)
        when IR::Loop
          @out.line('for (;;) {')
          @out.indented { block(ir.body, @placement.id_of(ir.body)) }
          @out.line('}')
        when IR::Each then each_loop(ir)
        when IR::Times then times_loop(ir)
        when IR::Break then @out.line('break;')
        when IR::Next then @out.line('continue;')
        when IR::Return then return_statement(ir)
        when IR::RaisePattern
          call_statement(Call.new(runtime.function(:error), [text(ctx), value(ir.code), value(ir.offset), value(ir.length)]))
        when IR::RaiseCError then throw_statement(value(ir.code))
        when IR::RaiseInternal then throw_statement(text(runtime.errors.internal))
        when IR::RaiseException then throw_statement(text(ir.exception.c_code))
        when IR::RescueCall then rescue_call_statement(ir)
        when IR::CResults then c_results_statement(ir)
        when IR::ArenaBoundary then arena_boundary_statement(ir)
        when IR::RescueClasses then rescue_classes_statement(ir)
        else raise "unknown statement #{ir.class}"
        end
      end

      def return_statement(ir)
        comments(ir)
        unless @method.fallible
          return @out.line('return;') unless ir.value

          return @out.statement('return ', value(ir.value), ';')
        end
        return leave(@out, nil) unless ir.value
        return leave(@out, fallible_call(ir.value)) if Calls::DIRECT_CALLS.include?(ir.value.class) && fallible_ir?(ir.value)

        leave(@out, value(ir.value))
      end
    end
  end
end
