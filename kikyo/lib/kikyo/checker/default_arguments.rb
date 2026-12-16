# frozen_string_literal: true

module Kikyo
  class Checker
    # Build a forwarding function only for arities used by translated code.
    # Defaults run on the callee's receiver after the supplied arguments.
    module DefaultArguments
      private

      def with_defaults(method, count)
        return method if method.external

        missing = method.params.size - count
        return method unless missing.positive? && method.node.parameters&.optionals&.size.to_i >= missing

        @default_methods[[method, count]] ||= begin
          wrapper = method.specialize(method.namespace, params: method.params.take(count))
          wrapper.generated_name = "#{method.c_name}_arity_#{count}"
          @default_targets[wrapper] = method
          @pending_methods << wrapper
          wrapper
        end
      end

      def default_function(wrapper, target)
        start(wrapper)
        @params = wrapper.params.map { |name, type| declare(name, type) }
        args = @params.map { IR::LocalRef.new(it, wrapper.node) }
        missing = target.params.drop(args.size)
        defaults = target.node.parameters.optionals.last(missing.size)
        body = missing.zip(defaults).map do |(name, type), param|
          rhs = value(param.value, type)
          local = declare(name, type)
          args << IR::LocalRef.new(local, param)
          IR::Assign.new(IR::LocalTarget.new(local, param), rhs, param)
        end
        call = IR::Call.new(target, nil, args, wrapper.node)
        body << (target.return_type == Types::VOID ? IR::Perform : IR::Return).new(call, wrapper.node)
        body = arena_boundary_statements(body, @params)
        written_structs(body)
        IR::Function.new(decl: wrapper, params: @params, body:, locals: @locals)
      end
    end
  end
end
