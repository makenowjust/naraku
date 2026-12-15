# frozen_string_literal: true

require_relative 'c_api'

module Kikyo
  # A CRuby binding is opt-in. Only conversions whose ownership is known are emitted.
  class CRuby
    INTEGERS = {
      'uint32_t' => %w[NUM2UINT UINT2NUM], 'uint64_t' => %w[NUM2ULL ULL2NUM],
      'int32_t' => %w[NUM2INT INT2NUM], 'int64_t' => %w[NUM2LL LL2NUM], 'size_t' => %w[NUM2SIZET SIZET2NUM]
    }.freeze

    def initialize(mapping, inputs: {}, results: {}, arrays: {})
      @mapping = mapping
      @inputs = INTEGERS.transform_values(&:first).merge(inputs)
      @results = INTEGERS.transform_values(&:last).merge(results)
      @arrays = arrays
    end

    def function(out, name, wrapper:)
      signature = @mapping.function(name) or raise CApi::Unsupported, "no declaration of #{name}"
      params = signature.inputs.map do |input|
        unless %i[value pointer].include?(input.kind) && input.params.size == 1 && input.params.first.name
          raise CApi::Unsupported, "#{name}: unsupported input #{input.kind}"
        end

        input.params.first
      end
      out.puts "static VALUE #{wrapper}(#{['VALUE self', *params.map { "VALUE #{it.name}" }].join(', ')}) {"
      params.each_with_index do |param, i|
        convert = @inputs.fetch(param.type.text) { raise CApi::Unsupported, "#{name}: no input conversion for #{param.type}" }
        out.puts "  #{param.type.text.sub(/ \*\z/, '*')} arg#{i} = #{convert}(#{param.name});"
      end

      output = signature.outputs.first
      if output
        raise CApi::Unsupported, "#{name}: unsupported outputs" unless signature.outputs.one? && output.kind == :fixed && signature.returned.kind == :count

        out.puts "  #{output.elem.c} items[#{output.fixed}];"
      end
      args = signature.slots.map { |kind, index, _| kind == :input ? "arg#{index}" : 'items' }
      call = "#{name}(#{args.join(', ')})"
      if output
        convert = @arrays.fetch(output.elem.c) { raise CApi::Unsupported, "#{name}: no array conversion for #{output.elem}" }
        out.puts "  size_t len = #{call};"
        out.puts "  return #{convert}(items, len);"
      elsif signature.returned.kind == :value
        c = signature.returned.type == Types::BOOL ? 'bool' : signature.returned.c
        convert = @results.fetch(c) { raise CApi::Unsupported, "#{name}: no result conversion for #{c}" }
        out.puts "  return #{convert}(#{call});"
      else
        raise CApi::Unsupported, "#{name}: unsupported return #{signature.returned.kind}"
      end
      out.puts '}'
      params.size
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
      out.puts '  return hash;', '}'
      fields.to_h { |key, _, put| [key, put] }
    end
  end
end
