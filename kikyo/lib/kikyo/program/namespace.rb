# frozen_string_literal: true

module Kikyo
  class Program
    # `Naraku` and `Naraku::Compiler` only hold the others.
    class Namespace
      attr_reader :names, :parent, :aliases, :constants, :records, :methods, :fields, :children
      attr_accessor :kind, :doc, :file, :node, :skipped

      def initialize(names, parent)
        @names = names
        @parent = parent
        @aliases = {}
        @constants = {}
        @records = {}
        @methods = {}
        @fields = {}
        @children = {}
        @doc = []
      end

      # Nil for `StandardError`.
      attr_accessor :superclass

      def name = names.join('::')
      def class? = kind == :class

      def exception? = kind == :exception

      def c_code = c_prefix.upcase

      def subclass_of?(other) = equal?(other) || (!superclass.nil? && superclass.subclass_of?(other))

      def c_prefix
        below = names.first(Program::ROOT.size) == Program::ROOT ? names.drop(Program::ROOT.size) : names.drop(1)
        ['ink', *below.map { Names.snake(it) }].join('_')
      end

      def c_struct = "#{c_prefix}_t"

      def nesting
        list = []
        ns = self
        while ns
          list << ns
          ns = ns.parent
        end
        list
      end
    end
  end
end
