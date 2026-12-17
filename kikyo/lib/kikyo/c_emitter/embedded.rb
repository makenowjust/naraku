# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The C of the containers that instances have in their structs, and of the
    # Structs that parameters point to.
    module Embedded
      include CCode

      private

      # An instance variable of the instance whose members start with `base`.
      def field_value(base, namespace, name)
        @embedded.embedded?(namespace, name) ? Address.new("#{base}#{name}") : text("#{base}#{name}")
      end

      def local_value(local) = @pointer_locals[local] ? Deref.new(local.c_name) : text(local.c_name)

      # A new container made in `place`, of the struct of an instance; the
      # container of another value is copied there, as nothing else has it.
      def embedded_into(place, ir)
        type = Types.storage(ir.type)
        case ir
        when IR::NewArray
          return @out.line("#{place} = (#{c_type(type)}){NULL, 0, 0};") unless ir.capacity

          call_statement(Call.new(array_fn(type, :init_capacity), [text(ctx), arena_for(ir), Address.new(place), value(ir.capacity)]))
        when IR::NewMap
          @out.line("#{place} = (#{c_type(type)}){NULL, 0, 0, {NULL, 0}};")
          map_entries(Address.new(place), ir)
        when IR::FilledArray
          args = [text(ctx), arena_for(ir), Address.new(place), value(ir.size), value(ir.value)]
          call_statement(Call.new(array_fn(type, :fill), args))
        when IR::ArrayLiteral
          @out.line("#{place} = (#{c_type(type)}){NULL, 0, 0};")
          array_literal_items(Address.new(place), ir)
        when IR::MapArray, IR::BlockArray then block_array_embedded(place, ir)
        else
          expr = value(ir)
          expr = text(save_value('value', ir.type, expr)) unless expr.flat.match?(/\A[a-z_][a-z0-9_]*\z/)
          @out.line("#{place} = *#{expr.flat};")
        end
      end
    end
  end
end
