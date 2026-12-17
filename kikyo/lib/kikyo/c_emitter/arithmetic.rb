# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Arithmetic
      include CCode

      private

      # C truncates toward zero. For a positive divisor only a negative
      # remainder requires correction, including for INT64_MIN.
      def floor_div(ir)
        dividend = save_value('dividend', Types::I64, value(ir.left))
        divisor = save_value('divisor', Types::I64, value(ir.right))
        text("#{dividend} / #{divisor} - (#{dividend} % #{divisor} < 0)", ADDITIVE)
      end

      def arith(ir)
        left = before_index_write(ir.left, ir.right)
        # C leaves arithmetic operands unordered. Finish calls on the left
        # before the right operand can advance the same receiver.
        check = Kikyo::Checks.for(ir)
        left = reusable(ir.left, left) if check || calls_method?(ir.right)
        right = value(ir.right)
        if check
          right = reusable(ir.right, right)
          overflow_asserts(ir, left, right)
        end
        arith_text(ir, left, right)
      end

      def arith_text(ir, left, right)
        prec = %i[* / %].include?(ir.op) ? MULTIPLICATIVE : ADDITIVE
        if ir.type == Types::I64 && [ir.left, ir.right].none? { c_int(it) == Types::I64 }
          if ir.left.is_a?(IR::IntLit)
            right = text("(int64_t)#{operand(right, UNARY)}", UNARY)
          else
            left = text("(int64_t)#{operand(left, UNARY)}", UNARY)
          end
        end
        text("#{operand(left, prec)} #{ir.op} #{operand(right, prec + 1)}", prec)
      end

      def assert_line(cond) = @out.statement('', Call.new(runtime.assertion, [text(cond)]), ';')

      def bound(type, which)
        return Types::BOUNDS[c_type(type)][which == :min ? 0 : 1] if Types::BOUNDS.key?(c_type(type))

        (which == :min ? type.min : type.max).to_s
      end

      def assert_in(range, c, type)
        assert_line("#{operand(c, RELATIONAL + 1)} >= #{bound(type, :min)}") if range.begin < type.min
        assert_line("#{operand(c, RELATIONAL + 1)} <= #{bound(type, :max)}") if range.end > type.max
      end

      # The conditions on the operands cannot overflow themselves.
      def overflow_asserts(ir, left, right)
        type = ir.type
        lr = range_of(ir.left)
        rr = range_of(ir.right)
        max = bound(type, :max)
        min = bound(type, :min)
        l = operand(left, RELATIONAL + 1)
        r = operand(right, RELATIONAL + 1)
        l_add = operand(left, ADDITIVE + 1)
        r_add = operand(right, ADDITIVE + 1)
        case ir.op
        when :+
          if lr.end + rr.end > type.max
            assert_line(
              if rr.begin >= 0 then "#{l} <= #{max} - #{r_add}"
              elsif lr.begin >= 0 then "#{r} <= #{max} - #{l_add}"
              else "#{r} <= 0 || #{l} <= #{max} - #{r_add}"
              end
            )
          end
          if lr.begin + rr.begin < type.min
            assert_line(
              if rr.end <= 0 then "#{l} >= #{min} - #{r_add}"
              elsif lr.end <= 0 then "#{r} >= #{min} - #{l_add}"
              else "#{r} >= 0 || #{l} >= #{min} - #{r_add}"
              end
            )
          end
        when :-
          if lr.begin - rr.end < type.min
            assert_line(
              if !type.signed? then "#{l} >= #{r}"
              elsif rr.begin >= 0 then "#{l} >= #{min} + #{r_add}"
              else "#{r} <= 0 || #{l} >= #{min} + #{r_add}"
              end
            )
          end
          if lr.end - rr.begin > type.max
            assert_line(rr.end <= 0 ? "#{l} <= #{max} + #{r_add}" : "#{r} >= 0 || #{l} <= #{max} + #{r_add}")
          end
        when :*
          mul_r = operand(right, MULTIPLICATIVE + 1)
          if type.signed?
            assert_line("#{r} == 0 || (#{l} >= #{min} / #{mul_r} && #{l} <= #{max} / #{mul_r})")
            return
          end
          mul_l = operand(left, MULTIPLICATIVE + 1)
          assert_line(
            if ir.right.is_a?(IR::IntLit) then "#{l} <= #{max} / #{mul_r}"
            elsif ir.left.is_a?(IR::IntLit) then "#{r} <= #{max} / #{mul_l}"
            else "#{r} == 0 || #{l} <= #{max} / #{mul_r}"
            end
          )
        end
      end

      # The index write is emitted as a statement. Capture earlier reads
      # before it can change their value, including in f(@i, TABLE[@i = n]).
      def before_index_write(ir, later)
        expr = value(ir)
        return expr unless @has_index_writes && ir.type.is_a?(Types::Int)
        return expr if ir.is_a?(IR::LocalRef) || ir.is_a?(IR::IntLit)

        IR.walk(later) { return text(save_value('before', ir.type, expr)) if it.is_a?(IR::AssignedIndex) }
        expr
      end

      def calls_method?(ir)
        IR.walk(ir) { return true if it.is_a?(IR::Call) }
        false
      end

      # A value that calls a method, which may have effects, is kept in a
      # temporary variable to be read again.
      def reusable(ir, c)
        return c unless calls_method?(ir)

        name = temp_name('value')
        @out.line("#{c_value(ir.type)} #{name} = #{c.flat};")
        text(name)
      end

      def negate_int(ir)
        inner = value(ir.operand)
        if Kikyo::Checks.for(ir)
          inner = reusable(ir.operand, inner)
          assert_line("#{operand(inner, EQUALITY + 1)} != #{bound(ir.type, :min)}")
        end
        # The operand is negated in `int64_t`: C would negate an unsigned one in
        # its type.
        inner = text("(int64_t)#{operand(inner, UNARY)}", UNARY) unless c_int(ir.operand) == Types::I64
        inner_text = inner.flat.start_with?('-') ? "(#{inner.flat})" : operand(inner, UNARY)
        text("-#{inner_text}", UNARY)
      end

      # Two integers of C are compared as their values, with casts where the
      # usual conversions of C would turn a signed value unsigned.
      def compare(ir)
        prec = %i[== !=].include?(ir.op) ? EQUALITY : RELATIONAL
        left = before_index_write(ir.left, ir.right)
        right = value(ir.right)
        return text("#{compared(left, EQUALITY)} == #{compared(right, EQUALITY + 1)}", EQUALITY) if ir.op == :equal?

        if ir.left.type.is_a?(Types::Array) || (ir.left.type.is_a?(Types::Bits) && !ir.left.type.int)
          fn = ir.left.type.is_a?(Types::Bits) ? bits_fn(ir.left.type, :equal) : array_fn(ir.left.type, :equal)
          equal = Call.new(fn, [left, right])
          return ir.op == :== ? equal : text("!#{equal.flat}", UNARY)
        end
        left, right = compare_casts(ir.left, ir.right, left, right) if ir.left.type.is_a?(Types::Int)
        text("#{compared(left, prec)} #{ir.op} #{compared(right, prec + 1)}", prec)
      end

      # A comparison as an operand of a comparison is in parentheses, as GCC
      # warns without them (-Wparentheses).
      def compared(expr, prec) = expr.prec <= RELATIONAL ? "(#{expr.flat})" : operand(expr, prec)

      def compare_casts(left_ir, right_ir, left, right)
        lt = c_int(left_ir)
        rt = c_int(right_ir)
        return [left, right] if lt.signed? == rt.signed?

        signed, unsigned = lt.signed? ? [lt, rt] : [rt, lt]
        literal = left_ir.is_a?(IR::IntLit) || right_ir.is_a?(IR::IntLit)
        return [left, right] if signed.max > unsigned.max && !literal

        type = unsigned.wide? ? unsigned : Types::I64
        left = text("(#{c_type(type)})#{operand(left, UNARY)}", UNARY) if lt != type
        right = text("(#{c_type(type)})#{operand(right, UNARY)}", UNARY) if rt != type
        [left, right]
      end

      # The C type of an integer expression as C sees it.
      def c_int(ir) = ir.is_a?(IR::Convert) && !ir.cast ? c_int(ir.value) : ir.type
    end
  end
end
