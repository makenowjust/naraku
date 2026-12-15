# frozen_string_literal: true

module Kikyo
  class CRuby
    # Emit wrappers from the checked Ruby declarations, before the signatures
    # lose the distinction between explicit parameters and runtime arguments.
    class Exports
      include CCode

      def initialize(project, prefix:, inputs: {}, results: {}, arena_inputs: {}, receivers: {}, runner: nil)
        @project = project
        @prefix = Names.identifier(prefix)
        @inputs = INTEGERS.transform_values(&:first).merge('bool' => 'RTEST').merge(inputs)
        @results = INTEGERS.transform_values(&:last).merge(results)
        @arena_inputs = arena_inputs
        @receivers = receivers
        @runner = Names.identifier(runner) if runner
      end

      def write(out, methods, register:)
        arities = {}
        methods.each do |decl|
          name = decl.c_name.delete_prefix("#{@project.prefix}_")
          fail_at(decl, "duplicate binding #{name}") if arities.key?(name)

          receiver = decl.instance? ? @receivers[decl.namespace.c_struct] : nil
          fail_at(decl, "no receiver conversion for #{decl.namespace.c_struct}") if decl.instance? && !receiver
          arity = (receiver ? receiver.fetch(:arity) : 0) + (receiver&.fetch(:unpack, nil) ? 1 : decl.params.size)
          fail_at(decl, 'CRuby supports at most 15 fixed arguments') if arity > 15

          emit(out, decl, "#{@prefix}_#{name}", receiver, arity)
          arities[name] = arity
        end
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

      def emit(out, decl, wrapper, receiver, arity)
        scoped = receiver || decl.fallible || decl.throws || decl.params.any? { |_, type| @arena_inputs.key?(conversion_key(type)) }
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
          if scoped
            lines.line("const VALUE values[] = {#{names.join(', ')}};") unless names.empty?
            lines.line("return #{@runner}(#{wrapper}_body, #{names.empty? ? 'NULL' : 'values'});")
          else
            invoke(lines, decl, names)
          end
        end
        lines.line('}')
        out.puts lines.to_s, ''
      end

      def invoke(lines, decl, values, receiver = nil)
        args = []
        args << text(ctx) if decl.fallible || decl.throws
        args << text('arena') if decl.fallible
        if receiver
          inputs = [ctx, 'arena', *values.shift(receiver.fetch(:arity))].map { text(it) }
          read = Call.new(receiver.fetch(:reader), inputs)
          args << text('instance') if decl.uses_self
          if (unpack = receiver[:unpack])
            lines.line("#{unpack}(#{values.first}, #{decl.params.size});")
            values = decl.params.each_index.map { "rb_ary_entry(#{values.first}, #{it})" }
          end
        end
        decl.params.each_with_index do |(key, type), i|
          c = c_value(type)
          if (reader = @arena_inputs[conversion_key(type)])
            expression = "#{reader}(#{ctx}, arena, #{values[i]})"
          else
            reader = @inputs[conversion_key(type)] or fail_at(decl, "no input conversion for #{key} (#{c})")
            expression = "#{reader}(#{values[i]})"
          end
          lines.line("#{c} input#{i} = #{expression};")
          args << text(decl.pointer_params[i] ? "&input#{i}" : "input#{i}")
        end
        # Conversions such as NUM2UINT can call Ruby and invalidate borrowed handles.
        if receiver
          prefix = decl.uses_self ? "#{decl.namespace.c_struct}* instance = " : ''
          lines.statement(prefix, read, ';')
        end
        call = Call.new(decl.c_name, args)
        if decl.return_type == Types::VOID
          lines.statement('', call, ';')
          lines.line('return Qnil;')
        else
          c = c_value(decl.return_type)
          lines.statement("#{c} output = ", call, ';')
          if c == 'bool' && !@results.key?(c)
            lines.line('return output ? Qtrue : Qfalse;')
          else
            writer = @results[conversion_key(decl.return_type)] or fail_at(decl, "no result conversion for #{c}")
            lines.line("return #{writer}(output);")
          end
        end
      end
    end
  end
end
