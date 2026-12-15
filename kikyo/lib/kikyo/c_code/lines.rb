# frozen_string_literal: true

module Kikyo
  module CCode
    class Lines
      attr_reader :lines

      def initialize
        @lines = []
        @indent = 0
      end

      def indent_text = '  ' * @indent

      def line(text = '')
        @lines << (text.empty? ? '' : "#{indent_text}#{text}")
      end

      # A label of the body of a function, out of its indentation as clang-format writes it.
      def label(name)
        @lines << "#{name}:"
      end

      def indented
        @indent += 1
        yield
      ensure
        @indent -= 1
      end

      # Breaks a statement that does not fit as clang-format does.
      def statement(prefix, expr, suffix)
        flat = "#{prefix}#{expr.flat}#{suffix}"
        return line(flat) if fits?(flat) || !(expr.is_a?(Call) || expr.is_a?(Braced) || expr.is_a?(Chain) || expr.is_a?(Cast) || expr.is_a?(Initializer))
        return chain(prefix, expr, suffix) if expr.is_a?(Chain)

        if expr.is_a?(Initializer)
          line("#{prefix}{")
          indented { expr.items.each { statement('', it, ',') } }
          return line("}#{suffix}")
        end

        if prefix.end_with?(' = ') && !prefix.start_with?('.') && fits?("  #{expr.flat}#{suffix}")
          line(prefix.rstrip)
          return indented { line("#{expr.flat}#{suffix}") }
        end

        return cast(prefix, expr, suffix) if expr.is_a?(Cast)

        if expr.is_a?(Braced)
          # The comma after the last field keeps clang-format from putting the
          # type of the compound literal on a line of its own.
          line("#{prefix}(#{expr.type}){")
          indented { expr.fields.each { |field, value| statement(".#{field} = ", value, ',') } }
          return line("}#{suffix}")
        end

        line("#{prefix}#{expr.name}(")
        indented do
          expr.args.each_with_index { |arg, i| statement('', arg, i == expr.args.size - 1 ? '' : ',') }
        end
        line(")#{suffix}")
      end

      # A cast of a call is broken after the cast if the call fits a line, and
      # in its arguments if not.
      def cast(prefix, expr, suffix)
        if prefix.end_with?(' = ') && !fits?("#{prefix}(#{expr.type})")
          line(prefix.rstrip)
          return indented { statement('', expr, suffix) }
        end
        if fits?("  #{expr.call.flat}#{suffix}")
          line("#{prefix}(#{expr.type})")
          return indented { line("#{expr.call.flat}#{suffix}") }
        end

        statement(prefix, Call.new("(#{expr.type})#{expr.call.name}", expr.call.args), suffix)
      end

      # The lines after the first are aligned with the first operand
      # (clang-format's `AlignOperands`).
      def chain(prefix, expr, suffix)
        first, *rest = expr.operands
        lines = ["#{prefix}#{first}"]
        rest.each_with_index do |operand, i|
          joined = "#{lines.last} #{expr.op} #{operand}"
          if fits?("#{joined}#{i == rest.size - 1 ? suffix : " #{expr.op}"}")
            lines[-1] = joined
          else
            lines[-1] += " #{expr.op}"
            lines << "#{' ' * prefix.size}#{operand}"
          end
        end
        lines[-1] += suffix
        lines.each { line(it) }
      end

      # clang-format puts no return type of a single keyword on its own line.
      def function_head(type, call, suffix)
        flat = "#{call.flat}#{suffix}"
        return line("#{type} #{flat}") if fits?("#{type} #{flat}")
        return statement("#{type} ", call, suffix) if !fits?(flat) || %w[void bool int].include?(type)

        line(type)
        line(flat)
      end

      def fits?(text) = indent_text.size + text.size <= COLUMNS

      # Takes the lines that the block writes out of these lines.
      def capture
        start = @lines.size
        yield
        @lines.slice!(start..)
      end

      def add(lines) = @lines.concat(lines)

      def comment(lines)
        lines.each { line(it.empty? ? '//' : "// #{it}") }
      end

      def doc(lines)
        return if lines.empty?

        line('/**')
        lines.each { line(it.empty? ? ' *' : " * #{it}") }
        line(' */')
      end

      def to_s = "#{@lines.join("\n")}\n"
    end
  end
end
