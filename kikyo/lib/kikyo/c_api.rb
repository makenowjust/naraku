# frozen_string_literal: true

require_relative 'types'

require_relative 'c_api/headers'
require_relative 'c_api/mapping'
require_relative 'c_api/signature'

module Kikyo
  # A module of C (`@kikyo c_header: PATH, c_prefix: PREFIX`), looked up lazily in the headers.
  class CApi
    class Unsupported < StandardError; end

    class Table
      def initialize(&lookup)
        @lookup = lookup
        @values = {}
      end

      def [](key) = @values.fetch(key) { @values[key] = @lookup.call(key) }
      def key?(key) = !self[key].nil?
    end

    # An enumerator, of the type of its enum, or an integer macro, of the narrowest type of its value.
    Constant = Data.define(:name, :type, :value, :c)

    attr_reader :names, :parent, :prefix, :header, :constants, :aliases, :records, :methods

    attr_accessor :mapping

    def initialize(names, parent, prefix, header)
      @names = names
      @parent = parent
      @prefix = prefix
      @header = header
      @methods = {}
      @constants = Table.new { @mapping.constant("#{prefix.upcase}_#{it}") }
      @aliases = Table.new do |name|
        if name == :range && @mapping.bindings.range&.name == "#{self.name}::range" then @mapping.bindings.range
        elsif name.end_with?('_t') then @mapping.named_type("#{prefix}_#{name}")
        end
      end
      @records = Table.new { @mapping.object("#{prefix}_#{Names.snake(it)}_t") }
    end

    def name = names.join('::')
    def kind = :module
    def class? = false
    def exception? = false
    def children = {}
    def fields = {}

    def nesting
      list = []
      ns = self
      while ns
        list << ns
        ns = ns.parent
      end
      list
    end

    def function(name) = @mapping.function("#{prefix}_#{name}")

    def object_struct(name)
      c = "#{prefix}_#{name}"
      record = @mapping.named_type(c) if @mapping.headers.struct(c)&.complete?
      record.is_a?(Types::Record) ? record : nil
    end
  end
end
