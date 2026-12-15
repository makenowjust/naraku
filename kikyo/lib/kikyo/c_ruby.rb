# frozen_string_literal: true

require_relative 'c_api'
require_relative 'c_code'
require_relative 'c_ruby/objects'
require_relative 'c_ruby/functions'
require_relative 'c_ruby/conversions'

module Kikyo
  # A CRuby binding is opt-in. Only conversions whose ownership is known are emitted.
  class CRuby
    include Objects
    include Functions
    include Conversions

    INTEGERS = {
      'uint32_t' => %w[NUM2UINT UINT2NUM], 'uint64_t' => %w[NUM2ULL ULL2NUM],
      'int32_t' => %w[NUM2INT INT2NUM], 'int64_t' => %w[NUM2LL LL2NUM], 'size_t' => %w[NUM2SIZET SIZET2NUM]
    }.freeze

    def initialize(mapping, inputs: {}, results: {}, arrays: {}, buffers: {}, records: {}, views: {}, copies: {},
                   helpers: {}, owners: {})
      @mapping = mapping
      @inputs = INTEGERS.transform_values(&:first).merge(inputs)
      @results = INTEGERS.transform_values(&:last).merge(results)
      @arrays = arrays
      @buffers = buffers
      @records = records
      @views = views
      @copies = copies
      @helpers = helpers
      @owners = owners
    end

    # The host validates the Hash and reads required fields. No pointer ownership is inferred.
    def record(out, name, prefix:, check:, field:)
      record = @mapping.named_type(name)
      raise CApi::Unsupported, "#{name}: expected a complete struct" unless record.is_a?(Types::Record)

      fields = record.fields.zip(record.types).map do |key, type|
        raise CApi::Unsupported, "#{name}.#{key}: expected an integer" unless type.is_a?(Types::Int)

        [key, @inputs.fetch(type.c), @results.fetch(type.c)]
      end
      out.puts "#{name} #{prefix}_get(VALUE value) {"
      out.puts "  VALUE hash = #{check}(value, #{fields.size});"
      out.puts "  #{name} result = {"
      fields.each { |key, get, _| out.puts %(    .#{key} = #{get}(#{field}(hash, "#{key}")),) }
      out.puts '  };', '  return result;', '}', ''
      out.puts "VALUE #{prefix}_new(const #{name}* value) {", '  VALUE hash = rb_hash_new();'
      fields.each { |key, _, put| out.puts %(  rb_hash_aset(hash, ID2SYM(rb_intern("#{key}")), #{put}(value->#{key}));) }
      out.puts '  return rb_obj_freeze(hash);', '}'
      fields.to_h { |key, _, put| [key, put] }
    end
  end
end
