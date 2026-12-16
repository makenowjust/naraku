# frozen_string_literal: true

require_relative 'names'

module Kikyo
  # Names of the context, arena and operations supplied by the host.
  class Runtime
    Errors = Data.define(:type, :success, :memory, :internal, :exception_limit)
    DEFAULT_ERRORS = Errors.new('int', '0', '1', '2', 255)

    DIRECTORY = File.expand_path('../../runtime', __dir__)

    attr_reader :managed_context, :prefix, :context, :header, :assertions_header, :sort_header, :parameter, :errors

    def self.standard(prefix:, allocator: nil, assertions_header: nil, sort_header: nil)
      new(prefix:, allocator:, assertions_header:, sort_header:)
    end

    def self.external(header:, managed_context: false, **) = new(header:, managed_context:, **)

    def initialize(prefix:, context: 'context', header: nil, assertions_header: nil, sort_header: nil,
                   parameter: 'ctx', errors: DEFAULT_ERRORS, allocator: nil, managed_context: true)
      raise ArgumentError, 'an external header supplies its own allocator' if header && allocator

      @allocator = allocator || File.join(DIRECTORY, 'allocator.h.in')
      @managed_context = managed_context
      @prefix = Names.identifier(prefix)
      @context = "#{prefix}_#{Names.identifier(context)}"
      @header = header
      @assertions_header = assertions_header
      @sort_header = sort_header
      @parameter = Names.identifier(parameter)
      @errors = errors
    end

    def write(out, bound: 0)
      return if header

      names = { 'GUARD' => "#{context.upcase}_RUNTIME_H", 'EXCEPTIONS' => exceptions, 'a' => arena, 'c' => context }
      template = File.read(File.join(DIRECTORY, 'standard.h.in')).sub('@allocator@') { File.read(@allocator).chomp }
      out.line
      names['arena_count'] = (2 + bound).to_s
      template.each_line { |line| out.line(line.chomp.gsub(/@(\w+)@/) { names.fetch(Regexp.last_match(1)) }) }
    end

    def function(name) = "#{context}_#{name}"
    def arena = "#{prefix}_arena"
    def assertion = assertions_header ? "#{prefix.upcase}_ASSERT" : 'assert'
    def exceptions = "#{context.upcase}_EXCEPTIONS"
  end
end
