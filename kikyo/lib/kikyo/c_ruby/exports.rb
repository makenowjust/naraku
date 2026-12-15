# frozen_string_literal: true

module Kikyo
  class CRuby
    # Emit wrappers from the checked Ruby declarations, before the signatures
    # lose the distinction between explicit parameters and runtime arguments.
    class Exports
      include CCode

      def initialize(project, prefix:, inputs: {}, results: {}, arena_inputs: {}, runner: nil)
        @project = project
        @prefix = Names.identifier(prefix)
        @inputs = INTEGERS.transform_values(&:first).merge('bool' => 'RTEST').merge(inputs)
        @results = INTEGERS.transform_values(&:last).merge(results)
        @arena_inputs = arena_inputs
        @runner = Names.identifier(runner) if runner
      end

      def write(out, methods, register:)
        arities = {}
        methods.each do |decl|
          name = decl.c_name.delete_prefix("#{@project.prefix}_")
          fail_at(decl, "duplicate binding #{name}") if arities.key?(name)

          fail_at(decl, 'CRuby supports at most 15 fixed arguments') if decl.params.size > 15
          emit(out, decl, "#{@prefix}_#{name}")
          arities[name] = decl.params.size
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

      def emit(out, decl, wrapper)
        scoped = decl.fallible || decl.throws || decl.params.any? { |_, type| @arena_inputs.key?(c_value(type)) }
        fail_at(decl, "#{decl} requires a runtime runner") if scoped && !@runner

        lines = Lines.new
        if scoped
          params = [context_param, arena_param, 'const VALUE* args'].map { text(it) }
          lines.function_head('static VALUE', Call.new("#{wrapper}_body", params), ' {')
          lines.indented { invoke(lines, decl, decl.params.each_index.map { "args[#{it}]" }) }
          lines.line('}')
          lines.line
        end
        names = decl.params.each_index.map { "value#{it}" }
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

      def invoke(lines, decl, values)
        args = []
        args << text(ctx) if decl.fallible || decl.throws
        args << text('arena') if decl.fallible
        decl.params.each_with_index do |(key, type), i|
          c = c_value(type)
          if (reader = @arena_inputs[c])
            expression = "#{reader}(#{ctx}, arena, #{values[i]})"
          else
            reader = @inputs[c] or fail_at(decl, "no input conversion for #{key} (#{c})")
            expression = "#{reader}(#{values[i]})"
          end
          lines.line("#{c} input#{i} = #{expression};")
          args << text(decl.pointer_params[i] ? "&input#{i}" : "input#{i}")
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
            writer = @results[c] or fail_at(decl, "no result conversion for #{c}")
            lines.line("return #{writer}(output);")
          end
        end
      end
    end
  end
end
