# frozen_string_literal: true

require_relative 'types'

module Kikyo
  # The C that `CEmitter` writes, laid out as clang-format does with the style
  # of Naraku.
  module CCode
    COLUMNS = 120

    # The precedences of C: the higher binds tighter.
    PRIMARY = 16
    UNARY = 15
    MULTIPLICATIVE = 13
    ADDITIVE = 12
    SHIFT = 11
    RELATIONAL = 10
    EQUALITY = 9
    BIT_AND = 8
    BIT_XOR = 7
    BIT_OR = 6
    AND = 5
    OR = 4
    CONDITIONAL = 3

    Text = Data.define(:text, :prec) do
      def flat = text
    end

    Call = Data.define(:name, :args) do
      def prec = PRIMARY
      def flat = "#{name}(#{args.map(&:flat).join(', ')})"
    end

    Braced = Data.define(:type, :fields) do
      def prec = PRIMARY
      def flat = "(#{type}){#{fields.map { |field, value| ".#{field} = #{value.flat}" }.join(', ')}}"
    end

    Chain = Data.define(:op, :operands, :prec) do
      def flat = operands.join(" #{op} ")
    end

    def text(text, prec = PRIMARY) = Text.new(text, prec)

    def operand(expr, prec) = expr.prec < prec ? "(#{expr.flat})" : expr.flat

    RESERVED = %w[
      auto break case char const continue default do double else enum extern float for goto if inline int long
      register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while
      bool true false compiler arena scratch scratch_mark self err out_result
    ].freeze

    def self.local_name(name)
      name = name.to_s
      RESERVED.include?(name) ? "#{name}_" : name
    end

    def array_fn(type, name) = "#{type.c.delete_suffix('_t')}_#{name}"
    def bits_fn(type, name) = "#{type.stem}_#{name}"
    def min_max_fn(op, type) = "ink_#{op}_#{type.stem.delete_prefix('ink_')}"
    def bit_length_fn(type) = "ink_bit_length_#{type.stem.delete_prefix('ink_')}"

    def call_line(out, prefix, name, args, suffix = ';') = out.statement(prefix, Call.new(name, args.map { text(it) }), suffix)

    def wrap(text, width = 80)
      text.split.each_with_object([+'']) do |word, lines|
        if lines.last.empty? then lines.last << word
        elsif lines.last.size + 1 + word.size <= width then lines.last << ' ' << word
        else lines << word.dup
        end
      end
    end

    def return_on_error(out)
      out.line('if (err != NK_SUCCESS) {')
      out.indented { out.line('return err;') }
      out.line('}')
    end

    def signature(method)
      params = []
      params.push('ink_compiler_t* compiler', 'nk_arena_t* arena') if method.fallible
      params << "#{method.namespace.c_struct}* self" if method.instance? && method.uses_self
      method.params.each { |name, type| params << "#{Types.c_value(type)} #{CCode.local_name(name)}" }
      result = method.return_type
      if method.fallible
        params << "#{Types.c_value(result)}* out_result" unless result == Types::VOID
        ret = 'nk_error_t'
      else
        ret = result == Types::VOID ? 'void' : Types.c_value(result)
      end
      params << 'void' if params.empty?
      [ret, Call.new(method.c_name, params.map { text(it) })]
    end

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

      def indented
        @indent += 1
        yield
      ensure
        @indent -= 1
      end

      # Breaks a statement that does not fit as clang-format does.
      def statement(prefix, expr, suffix)
        flat = "#{prefix}#{expr.flat}#{suffix}"
        return line(flat) if fits?(flat) || !(expr.is_a?(Call) || expr.is_a?(Braced) || expr.is_a?(Chain))
        return chain(prefix, expr, suffix) if expr.is_a?(Chain)

        if prefix.end_with?(' = ') && !prefix.start_with?('.') && fits?("  #{expr.flat}#{suffix}")
          line(prefix.rstrip)
          return indented { line("#{expr.flat}#{suffix}") }
        end

        if expr.is_a?(Braced)
          # clang-format puts the type of a compound literal on a line of its
          # own where the rest then fits.
          contents = expr.flat.delete_prefix("(#{expr.type})")
          if (prefix == 'return ' || prefix.empty?) && fits?(")#{contents}#{suffix}")
            line("#{prefix}(")
            indented { line(expr.type) }
            return line(")#{contents}#{suffix}")
          end

          line("#{prefix}(#{expr.type}){")
          indented do
            expr.fields.each_with_index { |(field, value), i| statement(".#{field} = ", value, i == expr.fields.size - 1 ? '' : ',') }
          end
          return line("}#{suffix}")
        end

        line("#{prefix}#{expr.name}(")
        indented do
          expr.args.each_with_index { |arg, i| statement('', arg, i == expr.args.size - 1 ? '' : ',') }
        end
        line(")#{suffix}")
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

      def function_head(type, call, suffix)
        flat = "#{call.flat}#{suffix}"
        return line("#{type} #{flat}") if fits?("#{type} #{flat}")
        return statement("#{type} ", call, suffix) unless fits?(flat)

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
