# frozen_string_literal: true

require_relative 'types'

require_relative 'c_code/lines'
require_relative 'c_code/type_names'

module Kikyo
  # Expressions and formatting shared by the C writers.
  module CCode
    include TypeNames

    def runtime = @project.runtime
    def ctx = runtime.parameter
    def context_param = "#{runtime.context}_t* #{ctx}"
    def arena_param = "#{runtime.arena}_t* arena"
    def copy_function(type) = "#{c_stem(CCopies.copied(type))}_copy"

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

    Cast = Data.define(:type, :call) do
      def prec = UNARY
      def flat = "(#{type})#{call.flat}"
    end

    Braced = Data.define(:type, :fields) do
      def prec = PRIMARY
      def flat = "(#{type}){#{fields.map { |field, value| ".#{field} = #{value.flat}" }.join(', ')}}"
    end

    # The initializer of a C array.
    Initializer = Data.define(:items) do
      def prec = PRIMARY
      def flat = "{#{items.map(&:flat).join(', ')}}"
    end

    Chain = Data.define(:op, :operands, :prec) do
      def flat = operands.join(" #{op} ")
    end

    # The address of a container that is in the struct of its instance.
    Address = Data.define(:place) do
      def prec = UNARY
      def flat = "&#{place}"
    end

    # The Struct that a parameter points to.
    Deref = Data.define(:pointer) do
      def prec = UNARY
      def flat = "*#{pointer}"
    end

    def text(text, prec = PRIMARY) = Text.new(text, prec)

    def operand(expr, prec) = expr.prec < prec ? "(#{expr.flat})" : expr.flat

    # The start of a member of the object that `expr` points to.
    def deref(expr) = expr.is_a?(Address) ? "#{expr.place}." : "#{operand(expr, PRIMARY)}->"

    # The start of a member of the Struct `expr`.
    def dot(expr) = expr.is_a?(Deref) ? "#{expr.pointer}->" : "#{operand(expr, PRIMARY)}."

    def self.bits_literal(type, value)
      return "(#{type.c}){{0}}" if value.zero?

      words = Array.new(type.words) do |i|
        word = (value >> (64 * i)) & ((1 << 64) - 1)
        if word.zero? then '0'
        elsif word == (1 << 64) - 1 then 'UINT64_MAX'
        elsif word <= 0xFFFF_FFFF then format('0x%X', word)
        else format('UINT64_C(0x%X)', word)
        end
      end
      "(#{type.c}){{#{words.join(', ')}}}"
    end

    def array_fn(type, name) = "#{c_type(type).delete_suffix('_t')}_#{name}"
    def bits_fn(type, name) = "#{type.stem}_#{name}"
    def min_max_fn(op, type) = "#{@project.prefix}_#{op}_#{short_stem(type)}"
    def bit_length_fn(type) = "#{@project.prefix}_bit_length_#{short_stem(type)}"

    def call_line(out, prefix, name, args, suffix = ';') = out.statement(prefix, Call.new(name, args.map { text(it) }), suffix)

    def cast_call(type, name, args) = Cast.new(type, Call.new(name, args.map { it.is_a?(String) ? text(it) : it }))

    def cast_line(out, prefix, type, name, args) = out.statement(prefix, cast_call(type, name, args), ';')

    def wrap(text, width = 80)
      text.split.each_with_object([+'']) do |word, lines|
        if lines.last.empty? then lines.last << word
        elsif lines.last.size + 1 + word.size <= width then lines.last << ' ' << word
        else lines << word.dup
        end
      end
    end

    def signature(method)
      params = []
      params.push(context_param, arena_param) if method.fallible
      params.push(context_param) if method.throws
      params << "#{method.namespace.c_struct}* self" if method.instance? && method.uses_self
      method.params.zip(method.pointer_params) do |(name, type), pointer|
        params << (pointer ? "const #{c_type(type)}* #{@project.local_name(name)}" : "#{c_value(type)} #{@project.local_name(name)}")
      end
      result = method.return_type
      ret = result == Types::VOID ? 'void' : c_value(result)
      params << 'void' if params.empty?
      [ret, Call.new(method.c_name, params.map { text(it) })]
    end
  end
end
