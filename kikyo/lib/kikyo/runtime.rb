# frozen_string_literal: true

require_relative 'names'

module Kikyo
  # Names of the context, arena and operations supplied by the host.
  class Runtime
    Errors = Data.define(:type, :success, :memory, :internal, :exception_limit)
    DEFAULT_ERRORS = Errors.new('int', '0', '1', '2', 255)

    attr_reader :prefix, :context, :header, :assertions_header, :sort_header, :parameter, :errors

    def self.standard(prefix:) = new(prefix:)

    def self.external(header:, **) = new(header:, **)

    def initialize(prefix:, context: 'context', header: nil, assertions_header: nil, sort_header: nil,
                   parameter: 'ctx', errors: DEFAULT_ERRORS)
      @prefix = Names.identifier(prefix)
      @context = "#{prefix}_#{Names.identifier(context)}"
      @header = header
      @assertions_header = assertions_header
      @sort_header = sort_header
      @parameter = Names.identifier(parameter)
      @errors = errors
    end

    def write(out)
      names = { 'GUARD' => "#{context.upcase}_RUNTIME_H", 'EXCEPTIONS' => exceptions, 'a' => arena, 'c' => context }
      template = File.read(File.expand_path('../../runtime/standard.h.in', __dir__))
      out.line
      template.each_line { |line| out.line(line.chomp.gsub(/@(\w+)@/) { names.fetch(Regexp.last_match(1)) }) }
    end

    def standard? = header.nil?
    def function(name) = "#{context}_#{name}"
    def arena = "#{prefix}_arena"
    def assertion = assertions_header ? "#{prefix.upcase}_ASSERT" : 'assert'
    def exceptions = "#{context.upcase}_EXCEPTIONS"
  end
end
