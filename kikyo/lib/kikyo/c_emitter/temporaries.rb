# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Temporaries
      include CCode

      PLACE = /\A[a-z_][a-z0-9_]*(?:(?:->|\.)[a-z_][a-z0-9_]*)*\z/

      private

      def stable(expr, type, base)
        place =
          case expr
          when Address then expr.place
          when Deref then expr.pointer
          else expr.flat
          end
        return expr if place.match?(PLACE)

        text(save_value(base, type, expr))
      end

      def save_value(base, type, expr)
        name = temp_name(base)
        @out.statement("#{c_value(type)} #{name} = ", expr, ';')
        name
      end

      # Use the same initializer as a local declaration, including multi-statement calls.
      def hoist(ir)
        name = temp_name(temp_base(ir))
        into(name, ir, declare: ir.type)
        text(name)
      end

      def temp_base(ir)
        case ir
        when IR::Call then Names.snake(ir.callee.name.to_s.delete_suffix('?').delete_suffix('!'))
        when IR::NewArray, IR::ArrayLiteral, IR::BlockArray then 'array'
        when IR::MapArray then 'mapped'
        when IR::Freeze then temp_base(ir.array)
        when IR::NewInstance then Names.snake(ir.type.klass.names.last)
        when IR::Slice then 'part'
        when IR::NewMap then ir.type.is_a?(Types::Set) ? 'set' : 'map'
        when IR::ArrayCache, IR::MapCache then 'cached'
        when IR::DupArray then 'copy'
        when IR::SortedCopy then 'sorted'
        when IR::Uniq then 'unique'
        when IR::Flatten then 'flat'
        when IR::Concat then 'joined'
        when IR::Quantified then { any: 'found', all: 'all', none: 'none' }.fetch(ir.kind)
        when IR::CCall then c_base(ir.function.name)
        when IR::CArrayField then ir.field.to_s
        else 'value'
        end
      end
    end
  end
end
