# frozen_string_literal: true

module Kikyo
  class Checker
    module CFunctions
      private

      def c_function_call(method, args, node, expected)
        if method.unresolved
          raise error(node, "#{method} is #{method.c_name} in C, which the translated methods do not call: its type is out of the subset " \
                            "(#{method.unresolved})")
        end
        raise error(node, "#{method} takes #{method.params.size} arguments, not #{args.size}") unless args.size == method.params.size
        return c_header_call(method, args, node) unless method.c_name.include?('{')

        bindings = {}
        bind(method.return_type, Types.thawed(expected), bindings) if expected
        params = method.params.map { |_, type| bound(method, type, bindings, node) }
        values = args.zip(params).map { |arg, type| value(arg, type) }
        type = bound(method, method.return_type, bindings, node)
        name = method.c_name.gsub(/\{(\w+)\}/) do
          variable = ::Regexp.last_match(1).to_sym
          raise error(node, "#{method} needs its #{variable} from where it goes (#{method.return_type})") unless bindings.key?(variable)

          Types.c_stem(bindings[variable]).delete_prefix('ink_')
        end
        written_call(method, name, params, type, values, node)
      end

      def bind(pattern, type, bindings)
        case pattern
        when Types::Variable then bindings[pattern.name] ||= type
        when Types::Array then bind(pattern.elem, type.elem, bindings) if type.is_a?(Types::Array)
        when Types::Set then bind(pattern.elem, type.elem, bindings) if type.is_a?(Types::Set)
        when Types::Optional then bind(pattern.inner, type.inner, bindings) if type.is_a?(Types::Optional)
        when Types::Map
          return unless type.is_a?(Types::Map)

          bind(pattern.key, type.key, bindings)
          bind(pattern.value, type.value, bindings)
        end
      end

      def bound(method, type, bindings, node)
        free = Types.variables(type) - bindings.keys
        raise error(node, "#{method} needs its #{free[0]} from where it goes (#{type})") unless free.empty?

        Types.substitute(type, bindings)
      end

      def written_call(method, name, params, type, values, node)
        kind = name.delete_prefix("#{Types.c_stem(type)}_") if type.is_a?(Types::Array)
        case [kind, params]
        in ['new_capacity', [Types::USIZE]] then IR::NewArray.new(type, values[0], node)
        else raise error(node, "#{name}, the C of #{method}, is not a function that Kikyo writes for #{params.join(', ')} -> #{type}")
        end
      end

      def c_header_call(method, args, node)
        function =
          begin
            @program.c_api.function(method.c_name)
          rescue CApi::Unsupported => e
            raise error(node, e.message)
          end
        raise error(node, "#{method.c_name}, the C of #{method}, is not a function of the headers") unless function
        raise error(node, "#{method.c_name}, the C of #{method}, gives #{function.results.size} results") if function.results.size > 1

        returned = function.results.first || Types::VOID
        same = method.params.zip(function.inputs).all? { |(_, type), input| [input.object, input.type].include?(type) }
        unless same && method.return_type == returned
          inputs = function.inputs.map { it.object || it.type }
          raise error(node, "the type of #{method} is not that of #{method.c_name}, (#{inputs.join(', ')}) -> #{returned}")
        end

        IR::CCall.new(function, args.zip(function.inputs).map { |arg, input| c_argument(arg, input) }, node)
      end
    end
  end
end
