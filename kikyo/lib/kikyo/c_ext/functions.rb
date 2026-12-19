# frozen_string_literal: true

module Kikyo
  class CExt
    # A block can supply a custom conversion for a whole argument list.
    module Functions
      def function(out, name, wrapper:, arguments: nil)
        fn = @mapping.headers.function(name) or raise CApi::Unsupported, "no declaration of #{name}"
        tags = @mapping.headers.annotations(name)
        raise CApi::Unsupported, "#{name}: excluded from bindings" if tags.key?('skip')

        if (owner = objects.find { it.release == name })
          return release_wrapper(out, fn, @owners.fetch(owner.type), wrapper)
        end

        lines = CCode::Lines.new
        raise CApi::Unsupported, 'expected argument names for the custom conversion' if block_given? && !arguments

        parameters, body = block_given? ? [arguments, nil] : direct(fn, tags)
        params = ['VALUE self', *parameters.map { "VALUE #{it}" }]
        lines.function_head('static VALUE', invocation(wrapper, params), ' {')
        lines.indented do
          if block_given?
            yield fn, lines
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

      private

      def invocation(name, args)
        CCode::Call.new(name, args.map { it.is_a?(String) ? CCode::Text.new(it, CCode::PRIMARY) : it })
      end

      def c_type(type) = type.text.gsub(/\b_Bool\b/, 'bool').sub(/ (\*+)\z/, '\1')

      def freeze_result(value) = @helpers[:freeze_result] ? "#{@helpers[:freeze_result]}(#{value})" : "rb_obj_freeze(#{value})"

      def state_initializer(fn, owner, tags)
        prefix = @owners.fetch(owner.type)
        params = fn.params.drop(1)
        body = ["VALUE state_obj = #{prefix}_alloc(#{prefix}_class);", "#{prefix}_data_t* state_data = #{prefix}_data(state_obj);"]
        borrow = []
        cleanup = []
        names = []
        args = []
        index = 0
        while index < params.size
          input, count = CApi::Signature.input_of(params, index, @mapping, fn.name)
          name = params[index].name
          retained = owner.retained.key?(name)
          names << name
          i = names.size - 1
          args.concat(retained ? retained_argument(body, borrow, owner.retained[name], input, i, tags) : convert_input(body, borrow, cleanup, input, i, tags))
          index += count
        end
        body.concat(borrow)
        body << "#{fn.name}(#{['&state_data->state', *args].join(', ')});"
        body << 'state_data->destroyed = false;' if owner.release
        body.concat(cleanup)
        body << 'return state_obj;'
        [names, body]
      end

      # A retained string is a frozen copy, which the owner marks so that its bytes stay where C reads them.
      def retained_argument(body, borrow, storage, input, i, tags)
        param = input.params.first
        name = param.name
        field = "state_data->retained_#{name}"
        var = "arg#{i}"
        if storage
          body << "#{c_type(param.type)} #{var} = #{storage.convert}(#{name}, &#{field});"
        elsif input.kind == :bytes
          body << "StringValue(#{name});" << "#{field} = rb_str_new_frozen(#{name});"
          borrow << "const uint8_t* #{var} = (const uint8_t*)RSTRING_PTR(#{field});"
          borrow << "size_t #{var}_len = (size_t)RSTRING_LEN(#{field});"
          return [var, "#{var}_len"]
        else
          prefix = @owners[param.type.name]
          raise CApi::Unsupported, "retained argument #{name} requires an owner or retained_input for #{param.type.name}" unless prefix

          body << "#{field} = #{name};"
          get = "#{prefix}_get(#{name})"
          get = "NIL_P(#{name}) ? NULL : #{get}" if tags['nullable']&.include?(name)
          borrow << "#{c_type(param.type)} #{var} = #{get};"
        end
        [var]
      end

      def direct(fn, tags)
        state = objects.find { it.is_a?(Objects::StateType) && it.initializer == fn.name }
        return state_initializer(fn, state, tags) if state

        body = []
        return owned_outputs(fn, tags) if tags['owned'] && tags['owned'] != ['return']

        # Strings and borrowed arrays have a pointer return that is not a Ruby-to-C value.
        last = fn.params.last
        view = last&.name == 'out_len' && last.type.text == 'size_t *' && fn.return_type.const && fn.return_type.pointers == 1
        borrowed = tags['borrowed']
        if tags['return'] || view || borrowed
          params = tags['return'] ? fn.params : fn.params[0...-1]
          inputs = []
          index = 0
          while index < params.size
            input, count = CApi::Signature.input_of(params, index, @mapping, fn.name)
            inputs << input
            index += count
          end
        elsif (discard = tags['discard'])
          signature = CApi::Signature.of(fn.with(params: fn.params[0...-discard.size]), @mapping)
          inputs = signature.inputs
        else
          signature = @mapping.function(fn.name)
          inputs = signature.inputs
        end
        names = inputs.map { it.params.first.name or raise CApi::Unsupported, 'unnamed argument' }
        cleanup = []
        # Ruby coercions (e.g. to_int) can free a cache or resize a string.
        # Borrow pointers only once these calls have finished.
        borrow = []
        args = inputs.each_with_index.map { |input, i| convert_input(body, borrow, cleanup, input, i, tags) }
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
          converter = @views[fn.return_type.text]
          value = if fn.return_type.name == 'uint8_t' && !converter
                    'rb_obj_freeze(rb_str_new((const char*)items, (long)length))'
                  elsif converter
                    freeze_result("#{converter}(items, length)")
                  else
                    array_result(body, CApi::Headers.type(fn.return_type.name), 'items', 'length', 'array', context: names.first)
                  end
        else
          value = convert_call(body, fn, signature, args, tags)
        end
        if cleanup.any?
          body << "VALUE converted = #{value};"
          body.concat(cleanup)
          value = 'converted'
        end
        [names, [*body, "return #{value};"]]
      end

      def convert_input(body, borrow, cleanup, input, i, tags)
        param = input.params.first
        name = param.name
        type = param.type
        var = "arg#{i}"
        case input.kind
        when :cap
          nullable = tags['nullable']&.first&.start_with?('out_')
          size = "NUM2SIZET(#{name})"
          size = "NIL_P(#{name}) ? 0 : #{size}" if nullable
          body << "size_t #{var} = #{size};"
          invalid = "#{var} >= (size_t)LONG_MAX"
          invalid += " || #{var} > #{tags['capacity'].last}" if tags['capacity']
          body << "if (#{invalid}) {" << '  rb_raise(rb_eArgError, "invalid capacity");' << '}'
          allocate = "rb_str_buf_new((long)(#{var} > 0 ? #{var} : 1))"
          allocate = "NIL_P(#{name}) ? Qnil : #{allocate}" if nullable
          body << "VALUE #{var}_buf = #{allocate};"
          [var]
        when :bytes
          body << "StringValue(#{name});"
          body << "#{@helpers.fetch(:nonempty)}(#{name});" if tags['nonempty'] == [name]
          cleanup << "RB_GC_GUARD(#{name});"
          borrow << "const uint8_t* #{var} = (const uint8_t*)RSTRING_PTR(#{name});"
          borrow << "size_t #{var}_len = (size_t)RSTRING_LEN(#{name});"
          [var, "#{var}_len"]
        when :array
          *bounded, limit = tags.fetch('buffer', [])
          if !bounded.include?(name) && (convert = @array_inputs[type.name])
            body << "Check_Type(#{name}, T_ARRAY);"
            body << "size_t #{var}_len = (size_t)RARRAY_LEN(#{name});"
            body << "VALUE #{var}_store = 0;"
            body << "#{type.name}* #{var} = ALLOCV_N(#{type.name}, #{var}_store, #{var}_len + 1);"
            body << "for (size_t i = 0; i < #{var}_len; i++) {"
            body << "  #{var}[i] = #{convert}(rb_ary_entry(#{name}, (long)i));" << '}'
            cleanup << "ALLOCV_END(#{var}_store);"
            return [var, "#{var}_len"]
          end
          read = @buffers[type.name]
          raise CApi::Unsupported, "no bounded input conversion for #{name}" unless bounded.include?(name) && read

          body << "#{type.name} #{var}[#{limit}];"
          body << "size_t #{var}_len = #{read}(#{name}, #{var}, #{limit});"
          [var, "#{var}_len"]
        when :value, :pointer
          cleanup << "RB_GC_GUARD(#{name});" if type.pointer?
          if tags['position']&.first == name
            expr = "#{@helpers.fetch(:position)}(#{tags['position'].last}, #{name})"
          elsif type.pointer? && (read = @records[type.name])
            if tags['nullable'] == [name]
              body << "#{type.name} #{var} = {0};"
              body << "if (!NIL_P(#{name})) {" << "  #{var} = #{read}(#{name});" << '}'
              body << "#{type.name}* #{var}_ptr = NIL_P(#{name}) ? NULL : &#{var};"
              return ["#{var}_ptr"]
            end
            body << "#{type.name} #{var} = #{read}(#{name});"
            return ["&#{var}"]
          else
            convert = @inputs[[type.text, name]] || @inputs[type.text]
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
          case output.kind
          when :view
            body << "const #{type}* #{var} = NULL;"
            body << "size_t #{var}_len = 0;"
            ["&#{var}", "&#{var}_len"]
          when :capped
            raise CApi::Unsupported, 'expected one byte buffer' unless type == 'uint8_t' && signature.outputs.one?

            buf = "arg#{output.cap}_buf"
            ptr = "(uint8_t*)RSTRING_PTR(#{buf})"
            ptr = "NIL_P(#{buf}) ? NULL : #{ptr}" if tags['nullable'] == [output.param.name]
            body << "uint8_t* #{var} = #{ptr};"
            var
          when :fixed
            body << "#{type} #{var}[#{output.fixed}];"
            var
          else
            raise CApi::Unsupported, "unsupported output #{output.kind}" unless %i[value list strings].include?(output.kind)

            body << "#{type == '_Bool' ? 'bool' : type} #{var} = {0};"
            "&#{var}"
          end
        end
        slots = signature.slots.map do |kind, index, part|
          slot = kind == :input ? args.fetch(index) : outputs.fetch(index)
          part ? slot.fetch(part) : slot
        end
        if (discard = tags['discard'])
          fn.params.last(discard.size).each_with_index do |param, i|
            type = c_type(param.type).delete_suffix('*')
            body << "#{type} ignored#{i} = {0};"
            slots << "&ignored#{i}"
          end
        end
        call = "#{fn.name}(#{slots.join(', ')})"
        values = []
        if tags['owned']
          prefix = @owners.fetch(fn.return_type.name)
          body << "VALUE owner = #{prefix}_new_owner();"
          body << "#{fn.return_type.name}** slot = #{prefix}_slot(owner);"
          body << "*slot = #{call};"
          return '*slot ? owner : Qnil'
        end
        capped = signature.outputs.find { it.kind == :capped }
        if capped || (tags['inout'] && signature.returned.result?)
          body << "#{c_type(fn.return_type)} returned = #{call};"
          call = 'returned'
        end
        if capped
          cap = "arg#{capped.cap}"
          body << "if (!NIL_P(#{cap}_buf)) {"
          body << "  if (returned.written > #{cap}) {" << '    rb_raise(rb_eRuntimeError, "invalid output length");' << '  }'
          body << "  rb_str_set_len(#{cap}_buf, (long)returned.written);" << '}'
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
        if (key = tags['inout']&.first)
          index = signature.inputs.index { it.params.first.name == key }
          type = signature.inputs.fetch(index).params.first.type
          raise CApi::Unsupported, "missing inout conversion for #{key}" unless @records[type.name]

          convert = @results.fetch("const #{type.name}*") { raise CApi::Unsupported, "missing result conversion for #{key}" }
          expr = "#{convert}(&arg#{index})"
          expr = "NIL_P(#{key}) ? Qnil : #{expr}" if tags['nullable'] == [key]
          body << "VALUE updated = #{expr};"
          values << 'updated'
        end
        signature.outputs.each_with_index do |output, i|
          values << output_value(body, output, "output#{i}", tags)
        end
        return 'Qnil' if values.empty?
        return values.first if values.one?

        if values.join(', ').size > 56
          values = values.map.with_index do |expr, index|
            body << "VALUE value#{index} = #{expr};"
            "value#{index}"
          end
        end
        "rb_obj_freeze(rb_ary_new_from_args(#{values.size}, #{values.join(', ')}))"
      end
    end
  end
end
