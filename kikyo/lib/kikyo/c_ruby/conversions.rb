# frozen_string_literal: true

module Kikyo
  class CRuby
    module Conversions
      private

      def output_value(body, output, var, tags)
        type = output.param.type.target
        if tags['cleanup']&.first == output.param.name
          copy = @copies.fetch(type.name)
          release = tags['cleanup'].last
          body << "VALUE copy = rb_ensure(#{copy}, (VALUE)&#{var}, release_#{release}, (VALUE)&#{var});"
          return freeze_result('copy')
        end
        return result(body, type, var) if output.kind == :value
        raise CApi::Unsupported, "missing cleanup for #{type}" unless output.kind == :fixed

        if (convert = @arrays[type.name])
          return freeze_result("#{convert}(#{var}, written)")
        end

        body << 'VALUE array = rb_ary_new_capa((long)written);'
        body << 'for (size_t i = 0; i < written; i++) {'
        inner = []
        item = result(inner, type, "#{var}[i]")
        inner.each { body << "  #{it}" }
        body << "  rb_ary_push(array, #{item});"
        body << '}'
        'rb_obj_freeze(array)'
      end

      def result(body, type, value)
        if (convert = @results[c_type(type)])
          expr = "#{convert}(#{value})"
          return type.pointer? ? freeze_result(expr) : expr
        end
        record = @mapping.headers.struct(type.name)
        unless record && !@mapping.headers.opaque?(type.name) && (!type.pointer? || (type.const && type.pointers == 1))
          raise CApi::Unsupported, "no result conversion for #{type}"
        end

        var = "record#{body.size}"
        body << "#{c_type(type)} #{var} = #{value};"
        body << "VALUE #{var}_hash = rb_hash_new();"
        lengths = @mapping.bindings.array_field_lengths[type.name]
        access = "#{var}#{type.pointer? ? '->' : '.'}"
        record.fields.each do |field|
          next if field.name == lengths&.last

          item = "#{access}#{field.name}"
          if field.type.array?
            len = field.name == lengths&.first ? "#{access}#{lengths.last}" : field.type.length
            array = "#{var}_#{field.name}"
            body << "VALUE #{array} = rb_ary_new_capa((long)#{len});"
            body << "for (size_t j = 0; j < #{len}; j++) {"
            body << "  rb_ary_push(#{array}, #{scalar(field.type.target, "#{item}[j]")});"
            body << '}'
            expr = "rb_obj_freeze(#{array})"
          else
            expr = scalar(field.type, item)
          end
          body << %(rb_hash_aset(#{var}_hash, ID2SYM(rb_intern("#{field.name}")), #{expr});)
        end
        "rb_obj_freeze(#{var}_hash)"
      end

      def scalar(type, value)
        convert = @results[c_type(type)] || ('INT2NUM' if @mapping.headers.enum(type.name))
        raise CApi::Unsupported, "no field conversion for #{type}" unless convert && !type.pointer?

        "#{convert}(#{value})"
      end
    end
  end
end
