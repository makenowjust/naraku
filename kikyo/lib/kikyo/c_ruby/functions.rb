# frozen_string_literal: true

module Kikyo
  class CRuby
    # Emit one wrapper per declaration. An adapter takes a typed function
    # pointer when conversion requires a protocol spanning multiple arguments.
    module Functions
      def function(out, name, wrapper:, adapter: nil, arguments: nil)
        fn = @mapping.headers.function(name) or raise CApi::Unsupported, "no declaration of #{name}"
        tags = @mapping.headers.annotations(name)
        raise CApi::Unsupported, "#{name}: excluded from bindings" if tags.key?('skip')

        if (owner = objects.find { it.release == name })
          return release_wrapper(out, fn, @owners.fetch(owner.type), wrapper)
        end

        lines = CCode::Lines.new
        parameters, body = adapter ? [arguments, nil] : direct(fn, tags)
        params = ['VALUE self', *parameters.map { "VALUE #{it}" }]
        lines.function_head('static VALUE', invocation(wrapper, params), ' {')
        lines.indented do
          if adapter
            call = invocation(adapter, [name, *parameters])
            lines.statement('VALUE converted = ', call, ';')
            lines.line("return #{freeze_result('converted')};")
          else
            body.each { lines.line(it) }
          end
        end
        lines.line('}')
        out.write(lines.to_s)
        parameters.size
      rescue CApi::Unsupported => e
        raise CApi::Unsupported, "#{name}: #{e.message}"
      end

      def adapter_declaration(out, name, adapter:, arguments:)
        fn = @mapping.headers.functions.fetch(name)
        params = fn.params.map { c_type(it.type) }
        params << 'void' if params.empty?
        lines = CCode::Lines.new
        lines.function_head("typedef #{c_type(fn.return_type)}", invocation("#{adapter}_fn", params), ';')
        args = ["#{adapter}_fn* call", *arguments.map { "VALUE #{it}" }]
        lines.function_head('VALUE', invocation(adapter, args), ';')
        out.write(lines.to_s)
      end

      private

      def invocation(name, args)
        CCode::Call.new(name, args.map { it.is_a?(String) ? CCode::Text.new(it, CCode::PRIMARY) : it })
      end

      def c_type(type) = type.text.gsub(/\b_Bool\b/, 'bool').sub(/ (\*+)\z/, '\1')

      def freeze_result(value) = @helpers[:freeze_result] ? "#{@helpers[:freeze_result]}(#{value})" : "rb_obj_freeze(#{value})"

      def direct(fn, tags)
        body = []
        # Strings and borrowed arrays have a pointer return that is not a Ruby-to-C value.
        view = @views[fn.return_type.text] if fn.params.last&.name == 'out_len'
        borrowed = tags['borrowed']
        if tags['return'] || view || borrowed
          params = tags['return'] ? fn.params : fn.params[0...-1]
          inputs = params.map { CApi::Signature::Input.new(kind: :value, type: nil, object: nil, params: [it]) }
        else
          signature = @mapping.function(fn.name)
          inputs = signature.inputs
        end
        names = inputs.map { it.params.first.name or raise CApi::Unsupported, 'unnamed argument' }
        guards = []
        # Ruby coercions (e.g. to_int) can free a cache or resize a string.
        # Borrow pointers only once these calls have finished.
        borrow = []
        args = inputs.each_with_index.map { |input, i| convert_input(body, borrow, guards, input, i, tags) }
        body.concat(borrow)
        if tags['return']
          body << "const uint8_t* message = #{fn.name}(#{args.flatten.join(', ')});"
          value = 'message ? rb_obj_freeze(rb_str_new_cstr((const char*)message)) : Qnil'
        elsif borrowed
          raise CApi::Unsupported, 'a borrowed output requires an error return' unless fn.return_type.text == @mapping.bindings.error&.c

          type = "const #{fn.params.last.type.name}*"
          body << "#{type} ptr = NULL;"
          body << "#{@helpers.fetch(:check_error)}(#{fn.name}(#{[*args.flatten, '&ptr'].join(', ')}));"
          value = "#{@results.fetch(type)}(ptr)"
        elsif view
          body << 'size_t length = 0;'
          body << "#{c_type(fn.return_type)} items = #{fn.name}(#{[*args.flatten, '&length'].join(', ')});"
          value = freeze_result("#{view}(items, length)")
        else
          value = convert_call(body, fn, signature, args, tags)
        end
        if guards.any?
          body << "VALUE converted = #{value};"
          guards.each { body << "RB_GC_GUARD(#{it});" }
          value = 'converted'
        end
        [names, [*body, "return #{value};"]]
      end

      def convert_input(body, borrow, guards, input, i, tags)
        param = input.params.first
        name = param.name
        type = param.type
        var = "arg#{i}"
        case input.kind
        when :bytes
          body << "StringValue(#{name});"
          body << "#{@helpers.fetch(:nonempty)}(#{name});" if tags['nonempty'] == [name]
          guards << name
          borrow << "const uint8_t* #{var} = (const uint8_t*)RSTRING_PTR(#{name});"
          borrow << "size_t #{var}_len = (size_t)RSTRING_LEN(#{name});"
          [var, "#{var}_len"]
        when :array
          key, limit = tags['buffer']
          read = @buffers[type.name]
          raise CApi::Unsupported, "no bounded input conversion for #{name}" unless key == name && read

          body << "#{type.name} #{var}[#{limit}];"
          body << "size_t #{var}_len = #{read}(#{name}, #{var}, #{limit});"
          [var, "#{var}_len"]
        when :value, :pointer
          guards << name if type.pointer?
          if tags['position']&.first == name
            expr = "#{@helpers.fetch(:position)}(#{tags['position'].last}, #{name})"
          elsif type.pointer? && (read = @records[type.name])
            body << "#{type.name} #{var} = #{read}(#{name});"
            return ["&#{var}"]
          else
            convert = @inputs[type.text]
            convert ||= "#{@owners[type.name]}_get" if type.pointers == 1 && @owners.key?(type.name)
            raise CApi::Unsupported, "no input conversion for #{type}" unless convert

            expr = "#{convert}(#{name})"
            expr = "NIL_P(#{name}) ? NULL : #{expr}" if tags['nullable'] == [name]
          end
          (type.pointer? ? borrow : body) << "#{c_type(type)} #{var} = #{expr};"
          [var]
        else raise CApi::Unsupported, "unsupported input #{input.kind}"
        end
      end

      def convert_call(body, fn, signature, args, tags)
        outputs = signature.outputs.map.with_index do |output, i|
          type = output.param.type.name
          var = "output#{i}"
          if output.kind == :fixed
            body << "#{type} #{var}[#{output.fixed}];"
            var
          else
            raise CApi::Unsupported, "unsupported output #{output.kind}" unless %i[value list strings].include?(output.kind)

            body << "#{type == '_Bool' ? 'bool' : type} #{var} = {0};"
            "&#{var}"
          end
        end
        slots = signature.slots.map { |kind, index, part| kind == :input ? args[index].fetch(part) : outputs.fetch(index) }
        call = "#{fn.name}(#{slots.join(', ')})"
        values = []
        if tags['owned']
          prefix = @owners.fetch(fn.return_type.name)
          body << "VALUE owner = #{prefix}_new_owner();"
          body << "#{fn.return_type.name}** slot = #{prefix}_slot(owner);"
          body << "*slot = #{call};"
          return '*slot ? owner : Qnil'
        end
        case signature.returned.kind
        when :count then body << "size_t written = #{call};"
        when :void then body << "#{call};"
        when :error
          raise CApi::Unsupported, 'missing error conversion' unless @helpers[:check_error]

          body << "#{@helpers[:check_error]}(#{call});"
        when :value, :struct, :object
          values << result(body, fn.return_type, call)
        else raise CApi::Unsupported, "unsupported return #{signature.returned.kind}"
        end
        signature.outputs.each_with_index do |output, i|
          values << output_value(body, output, "output#{i}", tags)
        end
        return 'Qnil' if values.empty?
        return values.first if values.one?

        "rb_obj_freeze(rb_ary_new_from_args(#{values.size}, #{values.join(', ')}))"
      end
    end
  end
end
