# frozen_string_literal: true

module Kikyo
  class CRuby
    module Conversions
      # A shared converter for a borrowed span, also usable from custom adapters.
      def array_converter(out, name, function)
        body = []
        value = array_result(body, CApi::Headers.type(name), 'items', 'length', 'array')
        out.puts "VALUE #{function}(const #{name}* items, size_t length) {"
        body.each { out.puts "  #{it}" }
        out.puts "  return #{value};", '}', ''
      end

      def record_converter(out, name, function)
        body = []
        value = record_result(body, CApi::Headers.type("const #{name} *"), 'input')
        out.puts "VALUE #{function}(const #{name}* input) {"
        body.each { out.puts "  #{it}" }
        out.puts "  return #{value};", '}', ''
      end

      private

      def output_value(body, output, var, tags)
        return "rb_obj_freeze(arg#{output.cap}_buf)" if output.kind == :capped

        type = output.param.type.target
        if output.kind == :view
          convert = @arrays[type.name]
          return freeze_result("#{convert}(#{var}, #{var}_len)") if convert

          return array_result(body, CApi::Headers.type(type.name), var, "#{var}_len", "#{var}_array")
        end
        if tags['cleanup']&.first == output.param.name
          copy = @copies.fetch(type.name)
          release = tags['cleanup'].last
          body << "VALUE copy = rb_ensure(#{copy}, (VALUE)&#{var}, release_#{release}, (VALUE)&#{var});"
          return freeze_result('copy')
        end
        return result(body, type, var) if output.kind == :value
        raise CApi::Unsupported, "missing cleanup for #{type}" unless output.kind == :fixed

        if type.name == 'uint8_t'
          body << "if (written > #{output.fixed}) {"
          body << '  rb_raise(rb_eRuntimeError, "invalid output length");' << '}'
          return "rb_obj_freeze(rb_str_new((const char*)#{var}, (long)written))"
        end
        if (convert = @arrays[type.name])
          return freeze_result("#{convert}(#{var}, written)")
        end

        array_result(body, type, var, 'written', 'array')
      end

      def array_result(body, type, items, length, var, context: nil, parents: [])
        raise CApi::Unsupported, "recursive array of #{type.name}" if parents.include?(type.name)

        body << "VALUE #{var} = rb_ary_new_capa((long)#{length});"
        index = parents.empty? ? 'i' : "j#{parents.size}"
        body << "for (size_t #{index} = 0; #{index} < #{length}; #{index}++) {"
        inner = []
        item = result(inner, type, "#{items}[#{index}]", context:, parents:)
        inner.each { body << "  #{it}" }
        body << "  rb_ary_push(#{var}, #{item});"
        body << '}'
        "rb_obj_freeze(#{var})"
      end

      def result(body, type, value, context: nil, parents: [])
        if (convert = @results[c_type(type)])
          expr = "#{convert}(#{value})"
          return type.pointer? ? freeze_result(expr) : expr
        end
        unless type.pointer?
          return "INT2NUM(#{value})" if @mapping.headers.enum(type.name)

          base = @mapping.headers.typedef(type.name)
          if base && !base.pointer? && !base.array? && (convert = @results[base.name])
            return "#{convert}(#{value})"
          end
        end

        record_result(body, type, value, context:, parents:)
      end

      def record_result(body, type, value, context: nil, parents: [])
        record = @mapping.headers.struct(type.name)
        unless record && !@mapping.headers.opaque?(type.name) && (!type.pointer? || (type.const && type.pointers == 1))
          raise CApi::Unsupported, "no result conversion for #{type}"
        end

        var = parents.empty? ? "record#{body.size}" : "nested#{parents.size}_#{body.size}"
        body << "#{c_type(type)} #{var} = #{value};"
        opts = @field_options.fetch(type.name, {})
        body << "VALUE #{var}_hash = rb_hash_new();" unless opts[:tuple]
        access = "#{var}#{type.pointer? ? '->' : '.'}"
        lengths = @mapping.field_lengths(record)
        fields = record.fields.reject { lengths.value?(it.name) }
        values = fields.map do |field|
          item = "#{access}#{field.name}"
          len = lengths[field.name] ? "#{access}#{lengths[field.name]}" : field.type.length
          key = opts.fetch(:rename, {}).fetch(field.name, field.name)
          expr = if len
                   sequence_field(body, field, item, len, "#{var}_#{field.name}", opts, context, [*parents, type.name])
                 elsif field.type.pointer?
                   raise CApi::Unsupported, "no length for #{type.name}.#{field.name}"
                 elsif (read = @results["const #{field.type.name}*"])
                   freeze_result("#{read}(&#{item})")
                 else
                   result(body, field.type, item, context:, parents: [*parents, type.name])
                 end
          local = "#{var}_field#{body.size}"
          if opts[:tuple] || expr.size > 54
            body << "VALUE #{local} = #{expr};"
            expr = local
          end
          body << %(rb_hash_aset(#{var}_hash, ID2SYM(rb_intern("#{key}")), #{expr});) unless opts[:tuple]
          expr
        end
        return "rb_obj_freeze(rb_ary_new_from_args(#{values.size}, #{values.join(', ')}))" if opts[:tuple]

        "rb_obj_freeze(#{var}_hash)"
      end

      def sequence_field(body, field, item, len, var, opts, context, parents)
        type = field.type
        if type.pointer? && type.name == 'uint8_t'
          if (helper = opts.fetch(:bytes, {})[field.name])
            raise CApi::Unsupported, "missing owner for #{field.name}" unless context

            return "rb_obj_freeze(#{helper}(#{context}, #{item}, #{len}))"
          end
          return "rb_obj_freeze(rb_str_new((const char*)#{item}, (long)#{len}))"
        end
        return freeze_result("#{@arrays[type.name]}(#{item}, #{len})") if @arrays.key?(type.name)

        array_result(body, CApi::Headers.type(type.name), item, len, var, context:, parents:)
      end
    end
  end
end
