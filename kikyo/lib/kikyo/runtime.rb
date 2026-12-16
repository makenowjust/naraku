# frozen_string_literal: true

require_relative 'names'

module Kikyo
  # Names of the context, arena and operations supplied by the host.
  class Runtime
    Errors = Data.define(:type, :success, :memory, :internal, :exception_limit)
    DEFAULT_ERRORS = Errors.new('int', '0', '1', '2', 255)

    DIRECTORY = File.expand_path('../../runtime', __dir__)

    attr_reader :array_clear, :managed_context, :prefix, :context, :header, :assertions_header, :sort_header, :parameter, :errors

    def self.standard(prefix:, allocator: nil, array_clear: :retain, assertions_header: nil, sort_header: nil)
      new(prefix:, allocator:, array_clear:, assertions_header:, sort_header:)
    end

    def self.external(header:, array_clear: :release, managed_context: false, **) = new(header:, array_clear:, managed_context:, **)

    def initialize(prefix:, context: 'context', header: nil, assertions_header: nil, sort_header: nil,
                   parameter: 'ctx', errors: DEFAULT_ERRORS, allocator: nil, array_clear: :retain, managed_context: true)
      raise ArgumentError, 'expected :retain or :release for array_clear' unless %i[retain release].include?(array_clear)
      raise ArgumentError, 'an external header supplies its own allocator' if header && allocator

      @allocator = allocator || File.join(DIRECTORY, 'allocator.h.in')
      @array_clear = array_clear
      @managed_context = managed_context
      @prefix = Names.identifier(prefix)
      @context = "#{prefix}_#{Names.identifier(context)}"
      @header = header
      @assertions_header = assertions_header
      @sort_header = sort_header
      @parameter = Names.identifier(parameter)
      @errors = errors
    end

    def write(out)
      return if header

      names = { 'GUARD' => "#{context.upcase}_RUNTIME_H", 'EXCEPTIONS' => exceptions, 'a' => arena, 'c' => context }
      template = File.read(File.join(DIRECTORY, 'standard.h.in')).sub('@allocator@') { File.read(@allocator).chomp }
      out.line
      template.each_line { |line| out.line(line.chomp.gsub(/@(\w+)@/) { names.fetch(Regexp.last_match(1)) }) }
    end

    def function(name) = "#{context}_#{name}"
    def arena = "#{prefix}_arena"
    def assertion = assertions_header ? "#{prefix.upcase}_ASSERT" : 'assert'
    def exceptions = "#{context.upcase}_EXCEPTIONS"
  end
end
