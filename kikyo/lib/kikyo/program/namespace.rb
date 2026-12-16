# frozen_string_literal: true

module Kikyo
  class Program
    class Namespace
      attr_reader :names, :parent, :aliases, :constants, :records, :methods, :fields, :nil_fields, :children
      attr_accessor :external, :cext, :kind, :doc, :file, :node, :skipped, :indexed_fields

      def initialize(names, parent, project)
        @project = project
        @names = names
        @parent = parent
        @aliases = {}
        @constants = {}
        @records = {}
        @methods = {}
        @fields = {}
        @nil_fields = Set.new
        @children = {}
        @doc = []
      end

      # Nil for a root class or a direct subclass of `StandardError`.
      attr_accessor :superclass

      def cext_fields = @cext_fields ||= []

      def name = names.join('::')
      def class? = %i[class reference_tuple].include?(kind)

      def exception? = kind == :exception

      def c_code = c_prefix.upcase

      def subclass_of?(other) = equal?(other) || (!superclass.nil? && superclass.subclass_of?(other))

      def c_prefix
        below = names.first(@project.root.size) == @project.root ? names.drop(@project.root.size) : names
        [@project.prefix, *below.map { Names.snake(it) }].join('_')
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
