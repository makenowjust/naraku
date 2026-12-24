# frozen_string_literal: true

require 'erb'
require_relative 'names'

module Kikyo
  # Names of the context, arena and operations supplied by the host.
  class Runtime
    Errors = Data.define(:type, :success, :memory, :internal, :exception_limit)
    DEFAULT_ERRORS = Errors.new('int', '0', '1', '2', 255)

    DIRECTORY = File.expand_path('../../runtime', __dir__)

    attr_reader :managed_context, :prefix, :context, :header, :assertions_header, :attributes_header, :sort_header, :parameter, :errors

    def self.standard(prefix:, allocator: nil, assertions_header: nil, attributes_header: nil, sort_header: nil)
      new(prefix:, allocator:, assertions_header:, attributes_header:, sort_header:)
    end

    def self.external(header:, managed_context: false, **) = new(header:, managed_context:, **)

    def initialize(prefix:, context: 'context', header: nil, assertions_header: nil, attributes_header: nil, sort_header: nil,
                   parameter: 'ctx', errors: DEFAULT_ERRORS, allocator: nil, managed_context: true)
      raise ArgumentError, 'an external header supplies its own allocator' if header && allocator

      @allocator = allocator || File.join(DIRECTORY, 'allocator.h.erb')
      @managed_context = managed_context
      @prefix = Names.identifier(prefix)
      @context = "#{prefix}_#{Names.identifier(context)}"
      @header = header
      @assertions_header = assertions_header
      @attributes_header = attributes_header
      @sort_header = sort_header
      @parameter = Names.identifier(parameter)
      @errors = errors
    end

    def write(out, bound: 0)
      return if header

      allocator = ERB.new(File.read(@allocator)).result_with_hash(arena:)
      template = ERB.new(File.read(File.join(DIRECTORY, 'standard.h.erb')))
      source = template.result_with_hash(
        guard: "#{context.upcase}_RUNTIME_H", exceptions:, arena:, context:,
        arena_count: 2 + bound, allocator: allocator.chomp
      )
      out.line
      source.each_line { |line| out.line(line.chomp) }
    end

    def function(name) = "#{context}_#{name}"
    def arena = "#{prefix}_arena"
    def assertion = assertions_header ? "#{prefix.upcase}_ASSERT" : 'assert'
    def counted_by(count) = attributes_header ? " #{prefix.upcase}_COUNTED_BY(#{count})" : ''
    def exceptions = "#{context.upcase}_EXCEPTIONS"
  end
end
