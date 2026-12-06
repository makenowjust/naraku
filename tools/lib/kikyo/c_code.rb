# frozen_string_literal: true

require_relative 'types'

module Kikyo
  # The C that `CEmitter` writes: expressions that know their precedence and
  # how to break a call or a chain of `&&` or `||` over lines, and the lines
  # of a file, as clang-format lays them out with the style of Naraku
  # (.clang-format: 2 spaces, 120 columns, the arguments of a call that does
  # not fit one per line).
  module CCode
    COLUMNS = 120

    # The precedences of C (the higher binds tighter).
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

    # An expression as text.
    Text = Data.define(:text, :prec) do
      def flat = text
    end

    # A call (`name(args)`), which may be broken over lines.
    Call = Data.define(:name, :args) do
      def prec = PRIMARY
      def flat = "#{name}(#{args.map(&:flat).join(', ')})"
    end

    # A compound literal of a struct (`(type){.field = value, ...}`), which
    # may be broken over lines as a call is.
    Braced = Data.define(:type, :fields) do
      def prec = PRIMARY
      def flat = "(#{type}){#{fields.map { |field, value| ".#{field} = #{value.flat}" }.join(', ')}}"
    end

    # The operands (texts) of `&&` or `||` (`op`, of the precedence `prec`),
    # which may be broken over lines after the operators.
    Chain = Data.define(:op, :operands, :prec) do
      def flat = operands.join(" #{op} ")
    end

    def text(text, prec = PRIMARY) = Text.new(text, prec)

    # The text of `expr` where an operand of the precedence `prec` is
    # (parenthesized if it binds less tightly).
    def operand(expr, prec) = expr.prec < prec ? "(#{expr.flat})" : expr.flat

    # The name in C of a local of Ruby: a keyword of C, or a name of the
    # translated C, takes `_` after it.
    RESERVED = %w[
      auto break case char const continue default do double else enum extern float for goto if inline int long
      register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while
      bool true false compiler self err out_result
    ].freeze

    def self.local_name(name)
      name = name.to_s
      RESERVED.include?(name) ? "#{name}_" : name
    end

    # The names of the functions of an array, a Hash or a Set of `type`
    # (`ink_u32_array_push`) and of `[a, b].max` of `type` (`ink_max_u32`).
    def array_fn(type, name) = "#{type.c.delete_suffix('_t')}_#{name}"
    def bits_fn(type, name) = "#{type.stem}_#{name}"
    def min_max_fn(op, type) = "ink_#{op}_#{type.name}"
    def bit_length_fn(type) = "ink_bit_length_#{type.name}"

    # Writes the statement of a call of `name` with the arguments `args` (the
    # texts of C), after `prefix`, broken over lines if it does not fit.
    def call_line(out, prefix, name, args, suffix = ';') = out.statement(prefix, Call.new(name, args.map { text(it) }), suffix)

    # The words of `text` in lines of at most `width` columns (for a comment).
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

    # The signature of the function of `method`: its return type, and its
    # name and parameters as a call (to be broken over lines as clang-format
    # breaks a long one).
    def signature(method)
      params = []
      params << 'ink_compiler_t* compiler' if method.fallible
      if method.instance? && method.uses_self
        params << (method.extern? ? "#{Types.c_value(method.namespace.extern_type)} self" : "#{method.namespace.c_struct}* self")
      end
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

    # The lines of a file, indented.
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

      # Writes `prefix`, `expr` and `suffix` on one line, or, if it does not
      # fit, the call `expr` of an assignment on the next line if it fits
      # there, or else with the arguments of the call one per line (and so a
      # compound literal, with its fields, or its type alone), or the
      # operands of a chain over lines (`chain`).
      def statement(prefix, expr, suffix)
        flat = "#{prefix}#{expr.flat}#{suffix}"
        return line(flat) if fits?(flat) || !(expr.is_a?(Call) || expr.is_a?(Braced) || expr.is_a?(Chain))
        return chain(prefix, expr, suffix) if expr.is_a?(Chain)

        if prefix.end_with?(' = ') && !prefix.start_with?('.') && fits?("  #{expr.flat}#{suffix}")
          line(prefix.rstrip)
          return indented { line("#{expr.flat}#{suffix}") }
        end

        if expr.is_a?(Braced)
          # clang-format puts the type of a compound literal after `return`
          # or as an argument of a call on a line of its own where the rest
          # then fits.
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

      # The operands of a chain after `prefix`, as many on a line as fit, a
      # line that another follows ending with the operator, and the lines
      # after the first aligned with the first operand (clang-format's
      # `AlignOperands`).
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

      # The declaration of a function or the head of its definition (`type`
      # with its qualifiers, the call of its name with its parameters, and
      # `;` or ` {`): on one line if it fits, else with the type on a line
      # of its own if the rest then fits, else with the parameters one per
      # line.
      def function_head(type, call, suffix)
        flat = "#{call.flat}#{suffix}"
        return line("#{type} #{flat}") if fits?("#{type} #{flat}")
        return statement("#{type} ", call, suffix) unless fits?(flat)

        line(type)
        line(flat)
      end

      def fits?(text) = indent_text.size + text.size <= COLUMNS

      # The lines that the block writes, taken out of these lines.
      def capture
        start = @lines.size
        yield
        @lines.slice!(start..)
      end

      # Adds lines taken by `capture`, one level deeper.
      def add_indented(lines)
        lines.each { @lines << (it.empty? ? it : "  #{it}") }
      end

      def add(lines) = @lines.concat(lines)

      def comment(lines)
        lines.each { line(it.empty? ? '//' : "// #{it}") }
      end

      # A comment of documentation (`/** ... */`).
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
