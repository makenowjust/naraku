# frozen_string_literal: true

require_relative 'c_code'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The C of the values of `T?` and of the unions for `CEmitter`.
  module COptionals
    include CCode

    private

    # A value of `T` as one of `T?`: in a struct with `present` for a tuple or
    # a Struct, and otherwise as it is (a `usize` asserted not to be
    # `SIZE_MAX`, which is `nil`).
    def some(ir)
      inner = value(ir.value)
      return Braced.new(ir.type.c, [[:present, text('true')], [:value, inner]]) if ir.type.boxed?

      if ir.check
        inner = reusable(ir.value, inner)
        assert_line("#{operand(inner, EQUALITY + 1)} != #{Types.c_nil(ir.type)}")
      end
      inner
    end

    # A value of `T?` known not to be `nil`, as one of `T`: the value of its
    # struct, or an integer of 64 bits cast back to `T`.
    def unwrap(ir)
      inner = value(ir.value)
      optional = ir.value.type
      if optional.boxed? then text("#{operand(inner, PRIMARY)}.value")
      elsif optional.widened? then text("(#{optional.inner.c})#{operand(inner, UNARY)}", UNARY)
      else inner
      end
    end

    # Whether a value of a union is of the class (`==`), or is not (`!=`).
    def tag_test(ir, op)
      union = ir.value.type.is_a?(Types::Optional) ? ir.value.type.inner : ir.value.type
      text("#{operand(value(ir.value), PRIMARY)}.tag #{op} #{union.tag.constant(union.symbol_of(ir.record))}", EQUALITY)
    end

    # Whether a value of `T?` is not `nil` (`present`), or is (not `present`).
    def present(ir, present)
      c = operand(value(ir), PRIMARY)
      type = ir.type
      op = present ? '!=' : '=='
      case type.inner
      when Types::Int, Types::Opaque, *Types::POINTERS then text("#{operand(value(ir), EQUALITY)} #{op} #{Types.c_nil(type)}", EQUALITY)
      when Types::Union then text("#{c}.tag #{op} #{type.inner.tag.constant(:none)}", EQUALITY)
      else present ? text("#{c}.present") : text("!#{c}.present", UNARY)
      end
    end

    # A value of a class of a union: its tag, and its fields (those of a new
    # one each, as are those of a value of a union in it; none for a class
    # without fields), designated one by one.
    def to_union(ir) = Braced.new(ir.union.c, union_fields(nil, ir))

    # The designators (under the member `prefix`) and the values of the
    # fields of a value of a class of a union.
    def union_fields(prefix, ir)
      union = ir.union
      fields = [[[prefix, :tag].compact.join('.'), text(union.tag.constant(union.symbol_of(ir.record)))]]
      member = [prefix, "as.#{union.member_of(ir.record)}"].compact.join('.')
      if ir.value.is_a?(IR::Compose)
        ir.record.fields.zip(ir.value.values) do |field, v|
          next fields.concat(union_fields("#{member}.#{field}", v)) if v.is_a?(IR::ToUnion)

          fields << ["#{member}.#{field}", value(v)]
        end
      elsif !ir.record.fields.empty?
        fields << [member, value(ir.value)]
      end
      fields
    end
  end
end
