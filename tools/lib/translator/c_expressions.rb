# frozen_string_literal: true

require_relative 'c_code'
require_relative 'ir'

module Translator
  # The C of the expressions for `CEmitter`. An expression that needs
  # statements before it (a call that may fail, a loop of `any?`, a case) is
  # made into a temporary variable before the statement that uses it.
  module CExpressions
    include CCode

    private

    # The C of an expression. A call that may fail (or an expression that
    # needs a loop) is made before the statement, into a temporary variable.
    def value(ir)
      case ir
      when IR::IntLit then text(int_text(ir))
      when IR::BoolLit then text(ir.value.to_s)
      when IR::EnumLit then text(ir.type.constant(ir.symbol))
      when IR::ConstRef then text(ir.const.c)
      when IR::ErrorCodeRef then text("NK_ERR_#{ir.name}")
      when IR::LocalRef then text(ir.local.c_name)
      when IR::FieldRef then text("self->#{ir.field.name}")
      when IR::Element then element(ir)
      when IR::ArraySize then text("#{operand(value(ir.array), PRIMARY)}->len")
      when IR::ArrayEmpty then text("#{operand(value(ir.array), PRIMARY)}->len == 0", EQUALITY)
      when IR::Member then text("#{operand(value(ir.base), PRIMARY)}.#{ir.field}")
      when IR::Arith then arith(ir)
      when IR::Compare then compare(ir)
      when IR::Logic then logic(ir)
      when IR::Not then negate(ir.operand)
      when IR::Convert
        inner = value(ir.value)
        ir.cast ? text("(#{ir.type.c})#{operand(inner, UNARY)}", UNARY) : inner
      when IR::Choice then choice(ir)
      when IR::MinMax then Call.new(min_max_fn(ir.op, ir.type), [value(ir.left), value(ir.right)])
      when IR::IntTest then int_test(ir)
      when IR::Contains then Call.new(array_fn(ir.array.type, :include), [value(ir.array), value(ir.value)])
      when IR::Compose then compose(ir)
      when IR::Call
        return hoist(ir) if ir.callee.fallible

        args = []
        args << (ir.receiver ? value(ir.receiver) : text('self')) if ir.callee.instance? && ir.callee.uses_self
        args.concat(ir.args.map { value(it) })
        Call.new(ir.callee.c_name, args)
      when IR::NewArray, IR::FilledArray, IR::DupArray, IR::CaseValue, IR::Quantified then hoist(ir)
      else raise "unknown expression #{ir.class}"
      end
    end

    def int_text(ir)
      slice = ir.node.is_a?(Prism::IntegerNode) ? ir.node.slice.delete('_') : ir.value.to_s
      slice = ir.value.to_s unless slice.match?(/\A(?:0x[0-9a-fA-F]+|\d+)\z/i) && Integer(slice) == ir.value
      slice
    end

    def element(ir)
      array = operand(value(ir.array), PRIMARY)
      case ir.which
      when :index then text("#{array}->items[#{value(ir.index).flat}]")
      when :first then text("#{array}->items[0]")
      when :last then text("#{array}->items[#{array}->len - 1]")
      end
    end

    def arith(ir)
      prec = %i[* / %].include?(ir.op) ? MULTIPLICATIVE : ADDITIVE
      left = value(ir.left)
      right = value(ir.right)
      if ir.type == Types::I64 && [ir.left, ir.right].none? { it.type == Types::I64 }
        if ir.left.is_a?(IR::IntLit)
          right = text("(int64_t)#{operand(right, UNARY)}", UNARY)
        else
          left = text("(int64_t)#{operand(left, UNARY)}", UNARY)
        end
      end
      text("#{operand(left, prec)} #{ir.op} #{operand(right, prec + 1)}", prec)
    end

    # Two integers of C are compared as their values, with casts where the
    # usual conversions of C would turn a signed value unsigned.
    def compare(ir)
      prec = %i[== !=].include?(ir.op) ? EQUALITY : RELATIONAL
      left = value(ir.left)
      right = value(ir.right)
      left, right = compare_casts(ir.left, ir.right, left, right) if ir.left.type.is_a?(Types::Int)
      text("#{operand(left, prec)} #{ir.op} #{operand(right, prec + 1)}", prec)
    end

    def compare_casts(left_ir, right_ir, left, right)
      lt = c_int(left_ir)
      rt = c_int(right_ir)
      return [left, right] if lt.signed? == rt.signed? || left_ir.is_a?(IR::IntLit) || right_ir.is_a?(IR::IntLit)

      signed, unsigned = lt.signed? ? [lt, rt] : [rt, lt]
      return [left, right] if signed.max > unsigned.max

      if lt.signed?
        [text("(#{rt.c})#{operand(left, UNARY)}", UNARY), right]
      else
        [left, text("(#{lt.c})#{operand(right, UNARY)}", UNARY)]
      end
    end

    # The C type of an integer expression as C sees it.
    def c_int(ir) = ir.is_a?(IR::Convert) && !ir.cast ? c_int(ir.value) : ir.type

    def logic(ir)
      op, prec = ir.op == :and ? ['&&', AND] : ['||', OR]
      left = value(ir.left)
      right_lines = @out.capture { @right = value(ir.right) }
      right = @right
      if right_lines.empty?
        # clang wants && in || in parentheses.
        left_text = ir.op == :or && left.prec == AND ? "(#{left.flat})" : operand(left, prec)
        right_text = ir.op == :or && right.prec == AND ? "(#{right.flat})" : operand(right, prec + 1)
        return text("#{left_text} #{op} #{right_text}", prec)
      end

      temp = temp_name(ir.op == :and ? 'both' : 'either')
      @out.line("bool #{temp} = #{left.flat};")
      @out.line("if (#{ir.op == :and ? temp : "!#{temp}"}) {")
      @out.add_indented(right_lines)
      @out.indented { @out.line("#{temp} = #{right.flat};") }
      @out.line('}')
      text(temp)
    end

    # The negation of a condition: a comparison turned over.
    def negate(ir)
      case ir
      when IR::Not then value(ir.operand)
      when IR::Compare
        opposite = { :< => :>=, :<= => :>, :> => :<=, :>= => :<, :== => :!=, :!= => :== }.fetch(ir.op)
        value(ir.with(op: opposite))
      when IR::ArrayEmpty then text("#{operand(value(ir.array), PRIMARY)}->len != 0", EQUALITY)
      else text("!#{operand(value(ir), UNARY)}", UNARY)
      end
    end

    def choice(ir)
      cond = value(ir.cond)
      lines = @out.capture do
        @then = value(ir.then_value)
        @else = value(ir.else_value)
      end
      return text("#{operand(cond, CONDITIONAL + 1)} ? #{operand(@then, CONDITIONAL + 1)} : #{operand(@else, CONDITIONAL)}", CONDITIONAL) if lines.empty?

      hoist(ir)
    end

    def int_test(ir)
      x = value(ir.operand)
      case ir.test
      when :odd then text("#{operand(x, MULTIPLICATIVE)} % 2 != 0", EQUALITY)
      when :even then text("#{operand(x, MULTIPLICATIVE)} % 2 == 0", EQUALITY)
      when :zero then text("#{operand(x, EQUALITY)} == 0", EQUALITY)
      when :positive then text("#{operand(x, RELATIONAL)} > 0", RELATIONAL)
      end
    end

    def compose(ir)
      fields = ir.type.fields.zip(ir.values).map { |f, v| ".#{f} = #{value(v).flat}" }
      text("(#{ir.type.c}){#{fields.join(', ')}}")
    end

    # Makes the value of `ir` into a new temporary variable, and returns it.
    def hoist(ir)
      name = temp_name(temp_base(ir))
      type = ir.type
      case ir
      when IR::Quantified then quantified_into(name, ir, declare: true)
      when IR::CaseValue, IR::Choice
        @out.line("#{Types.c_value(type)} #{name};")
        branch_into(name, ir, true)
      else
        @out.line("#{Types.c_value(type)} #{name};")
        call_checked(fallible_call(ir, text("&#{name}")))
      end
      text(name)
    end

    def temp_base(ir)
      case ir
      when IR::Call then Translator.snake(ir.callee.name.to_s.delete_suffix('?').delete_suffix('!'))
      when IR::NewArray then 'array'
      when IR::DupArray then 'copy'
      when IR::Quantified then { any: 'found', all: 'all', none: 'none' }.fetch(ir.kind)
      else 'value'
      end
    end

    def quantified_into(lvalue, ir, declare: false)
      found, initial = { any: %w[true false], all: %w[false true], none: %w[false true] }.fetch(ir.kind)
      @out.line("#{'bool ' if declare}#{lvalue} = #{initial};")
      array = loop_array(ir.array)
      index = fresh_index
      @loop_indices.push(index)
      @out.line("for (size_t #{index} = 0; #{index} < #{array}->len; #{index}++) {")
      @out.indented do
        @out.line("#{Types.c_value(ir.param.type)} #{ir.param.c_name} = #{array}->items[#{index}];")
        cond = ir.kind == :all ? negate(ir.cond) : value(ir.cond)
        @out.line("if (#{cond.flat}) {")
        @out.indented do
          @out.line("#{lvalue} = #{found};")
          @out.line('break;')
        end
        @out.line('}')
      end
      @out.line('}')
      @loop_indices.pop
    end
  end
end
