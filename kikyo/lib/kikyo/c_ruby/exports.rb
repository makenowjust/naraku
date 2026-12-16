# frozen_string_literal: true

module Kikyo
  class CRuby
    # Emit wrappers from the checked Ruby declarations, before the signatures
    # lose the distinction between explicit parameters and runtime arguments.
    class Exports
      include CCode

      def initialize(project, prefix:, inputs: {}, results: {}, arena_inputs: {}, arena_results: {}, receivers: {},
                     arguments: {}, runner: nil, adapters: {})
        @project = project
        @prefix = Names.identifier(prefix)
        @inputs = INTEGERS.transform_values(&:first).merge('bool' => 'RTEST').merge(inputs)
        @results = INTEGERS.transform_values(&:last).merge(results)
        @arena_inputs = arena_inputs
        @arena_results = arena_results
        @arguments = arguments
        @adapters = adapters.transform_keys(&:to_s)
        @receivers = receivers
        @runner = Names.identifier(runner) if runner
      end

      def write(out, methods, register:)
        arities = {}
        methods.each do |decl|
          function = decl.initializer? ? "#{decl.namespace.c_prefix}_new" : decl.c_name
          name = function.delete_prefix("#{@project.prefix}_")
          fail_at(decl, "duplicate binding #{name}") if arities.key?(name)

          adapter = @adapters[name]
          receiver = adapter ? nil : receiver_for(decl, name)
          arity = if adapter
                    decl.params.size + (decl.instance? && !decl.initializer? ? 1 : 0)
                  else
                    binding_arity(decl, receiver)
                  end
          fail_at(decl, 'CRuby supports at most 15 fixed arguments') if arity > 15

          emit(out, decl, "#{@prefix}_#{name}", receiver, arity, adapter)
          arities[name] = arity
        end
        unknown = @adapters.keys - arities.keys
        raise ArgumentError, "unknown cext adapters: #{unknown.join(', ')}" unless unknown.empty?

        if register
          out.puts "static void #{Names.identifier(register)}(VALUE mod) {"
          arities.each { |name, arity| out.puts CRuby.registration('mod', name, "#{@prefix}_#{name}", arity) }
          out.puts '}'
        end
        arities
      end

      private

      def fail_at(decl, message)
        raise Error.at(decl.file.path, decl.node, "@kikyo cext: #{message}")
      end

      def conversion_key(type)
        type.is_a?(Types::Optional) ? "#{c_value(type)}?" : c_value(type)
      end

      def receiver_for(decl, name)
        fail_at(decl, "constructor requires an adapter for #{name}") if decl.initializer?
        receiver = decl.instance? ? @receivers[decl.namespace.c_struct] : nil
        fail_at(decl, "no receiver conversion for #{decl.namespace.c_struct}") if decl.instance? && !receiver
        fail_at(decl, 'receiver writer requires by_value') if receiver && receiver[:writer] && !receiver[:by_value]
        receiver
      end

      def binding_arity(decl, receiver)
        layout = @arguments[decl.c_name]
        if layout
          names = layout.flat_map { it.is_a?(Hash) ? it.fetch(:into) : it }
          fail_at(decl, 'arguments must cover each parameter once') unless names.tally == decl.params.map(&:first).tally
        end
        arity = receiver&.fetch(:unpack, nil) ? 1 : (layout || decl.params).size
        arity += receiver.fetch(:arity) if receiver
        arity
      end

      def emit(out, decl, wrapper, receiver, arity, adapter)
        scoped = !adapter && needs_runner?(decl, receiver)
        fail_at(decl, "#{decl} requires a runtime runner") if scoped && !@runner

        lines = Lines.new
        if scoped
          params = [context_param, arena_param, 'const VALUE* args'].map { text(it) }
          lines.function_head('static VALUE', Call.new("#{wrapper}_body", params), ' {')
          lines.indented { invoke(lines, decl, Array.new(arity) { "args[#{it}]" }, receiver) }
          lines.line('}')
          lines.line
        end
        names = Array.new(arity) { "value#{it}" }
        params = ['VALUE self', *names.map { "VALUE #{it}" }].map { text(it) }
        lines.function_head('static VALUE', Call.new(wrapper, params), ' {')
        lines.indented do
          if adapter
            args = [decl.c_name, *names].map { text(it) }
            lines.statement('return ', Call.new(Names.identifier(adapter), args), ';')
          elsif scoped
            lines.line("const VALUE values[] = {#{names.join(', ')}};") unless names.empty?
            lines.line("return #{@runner}(#{wrapper}_body, #{names.empty? ? 'NULL' : 'values'});")
          else
            invoke(lines, decl, names, receiver)
          end
        end
        lines.line('}')
        out.puts lines.to_s, ''
      end

      def needs_runner?(decl, receiver)
        (receiver && !receiver[:by_value]) || decl.fallible || decl.throws || @arguments[decl.c_name]&.any?(Hash) ||
          @arena_results.key?(conversion_key(decl.return_type)) || decl.params.any? { @arena_inputs.key?(conversion_key(it.last)) }
      end

      # A Ruby argument may supply several C parameters, in any order.
      def read_inputs(lines, decl, values)
        indices = decl.params.map(&:first).each_with_index.to_h
        layout = @arguments.fetch(decl.c_name, indices.keys)
        layout.zip(values).each do |param, value|
          if param.is_a?(Hash)
            outputs = param.fetch(:into).map do |key|
              i = indices.fetch(key)
              lines.line("#{c_value(decl.params[i].last)} input#{i};")
              "&input#{i}"
            end
            args = [ctx, 'arena', value, *outputs].map { text(it) }
            lines.statement('', Call.new(param.fetch(:reader), args), ';')
          else
            i = indices.fetch(param)
            type = decl.params[i].last
            key = conversion_key(type)
            if (reader = @arena_inputs[key])
              expression = "#{reader}(#{ctx}, arena, #{value})"
            else
              reader = @inputs[[decl.c_name, param]] || @inputs[key] or fail_at(decl, "no input conversion for #{param} (#{key})")
              expression = "#{reader}(#{value})"
            end
            lines.line("#{c_value(type)} input#{i} = #{expression};")
          end
        end
      end

      def invoke(lines, decl, values, receiver = nil)
        args = []
        args << text(ctx) if decl.fallible || decl.throws
        args << text('arena') if decl.fallible
        if receiver
          inputs = values.shift(receiver.fetch(:arity))
          inputs.unshift(ctx, 'arena') unless receiver[:by_value]
          inputs.map! { text(it) }
          read = Call.new(receiver.fetch(:reader), inputs)
          args << text(receiver[:by_value] ? '&instance' : 'instance') if decl.uses_self
          if (unpack = receiver[:unpack])
            count = @arguments.fetch(decl.c_name, decl.params).size
            lines.line("#{unpack}(#{values.first}, #{count});")
            values = Array.new(count) { "rb_ary_entry(#{values.first}, #{it})" }
          end
        end
        read_inputs(lines, decl, values)
        decl.params.each_index do |i|
          args << text(decl.pointer_params[i] ? "&input#{i}" : "input#{i}")
        end
        # Conversions such as NUM2UINT can call Ruby and invalidate borrowed handles.
        if receiver
          pointer = receiver[:by_value] ? '' : '*'
          prefix = decl.uses_self ? "#{decl.namespace.c_struct}#{pointer} instance = " : ''
          lines.statement(prefix, read, ';')
        end
        call = Call.new(decl.c_name, args)
        void = decl.return_type == Types::VOID
        c = c_value(decl.return_type) unless void
        lines.statement(void ? '' : "#{c} output = ", call, ';')
        lines.statement('', Call.new(receiver[:writer], [text('&instance')]), ';') if decl.uses_self && receiver && receiver[:writer]
        if void
          lines.line('return Qnil;')
        else
          key = conversion_key(decl.return_type)
          if (writer = @arena_results[key])
            lines.line("return #{writer}(#{ctx}, arena, output);")
          elsif c == 'bool' && !@results.key?(c)
            lines.line('return output ? Qtrue : Qfalse;')
          else
            writer = @results[key] or fail_at(decl, "no result conversion for #{key}")
            lines.line("return #{writer}(output);")
          end
        end
      end
    end
  end
end
