# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The C of the values of `T?` and of the unions for `CEmitter`.
    module Optionals
      include CCode

      private

      # An unboxed `T?` takes a value of `T` for `nil`: the value is asserted not to be it.
      def some(ir)
        inner = value(ir.value)
        return Braced.new(c_type(ir.type), [[:present, text('true')], [:value, inner]]) if ir.type.boxed?

        if Kikyo::Checks.for(ir)
          inner = reusable(ir.value, inner)
          assert_line("#{operand(inner, EQUALITY + 1)} != #{c_nil(ir.type)}")
        end
        inner
      end

      def unwrap(ir)
        inner = value(ir.value)
        optional = ir.value.type
        if ir.is_a?(IR::CheckedUnwrap)
          @out.line("if (#{presence_test(inner, optional, false).flat}) {")
          @out.indented { throw_statement(text(runtime.errors.internal)) }
          @out.line('}')
        end
        if optional.boxed? then text("#{operand(inner, PRIMARY)}.value")
        elsif optional.widened? then text("(#{optional.inner.c})#{operand(inner, UNARY)}", UNARY)
        else inner
        end
      end

      def tag_test(ir, op)
        union = ir.value.type.is_a?(Types::Optional) ? ir.value.type.inner : ir.value.type
        text("#{operand(value(ir.value), PRIMARY)}.tag #{op} #{union.tag.constant(union.symbol_of(ir.record))}", EQUALITY)
      end

      def present(ir, present)
        presence_test(value(ir), ir.type, present)
      end

      def presence_test(expr, type, present)
        c = operand(expr, PRIMARY)
        op = present ? '!=' : '=='
        case type.inner
        when Types::BOOL, Types::Int, Types::Enum, Types::Opaque, *Types::POINTERS then text("#{operand(expr, EQUALITY)} #{op} #{c_nil(type)}", EQUALITY)
        when Types::Union then text("#{c}.tag #{op} #{type.inner.tag.constant(:none)}", EQUALITY)
        when Types::Bits
          equal = "#{bits_fn(type.inner, :equal)}(#{operand(expr, CONDITIONAL)}, #{c_nil(type)})"
          present ? text("!#{equal}", UNARY) : text(equal)
        else present ? text("#{c}.present") : text("!#{c}.present", UNARY)
        end
      end

      def to_union(ir) = Braced.new(ir.union.c, union_fields(nil, ir))

      def union_fields(prefix, ir)
        union = ir.union
        fields = [[[prefix, :tag].compact.join('.'), text(union.tag.constant(union.symbol_of(ir.record)))]]
        member = [prefix, "as.#{union.member_of(ir.record)}"].compact.join('.')
        if ir.value.is_a?(IR::Compose)
          ir.record.fields.zip(ir.value.values) do |field, v|
            next fields.concat(union_fields("#{member}.#{field}", v)) if v.is_a?(IR::ToUnion)

            fields << ["#{member}.#{field}", value(v)]
          end
        elsif ir.record.is_a?(Types::MethodTarget) || ir.record.is_a?(Types::ArrayTarget) || ir.record.is_a?(Types::Instance) || !ir.record.fields.empty?
          fields << [member, value(ir.value)]
        end
        fields
      end
    end
  end
end
