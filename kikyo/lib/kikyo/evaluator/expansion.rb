# frozen_string_literal: true

require_relative '../evaluator'

module Kikyo
  class Evaluator
    # Specialize the prefix of an instance method up to a selected eval.
    # Only explicitly registered Ruby methods may run during translation.
    class Expansion < Evaluator
      UNKNOWN = Object.new.freeze
      Spec = Data.define(:arguments, :constants, :calls)

      def initialize(path, spec)
        super(path) do |ref|
          spec.constants.fetch(ref.name) { raise error(ref, "unknown expansion constant #{ref.name}") }
        end
        @spec = spec
        @fields = {}
        @locals = spec.arguments.dup
      end

      def expand(method)
        result = statements(method.body)
        raise error(method, "no selected eval in #{method.name}") unless result

        file = Program::SourceFile.new("#{@path}:#{result.location.start_line} (eval)", source(result))
        definitions = file.prism.value.statements&.body || []
        unless definitions.any? && definitions.all? { it.is_a?(Prism::DefNode) && it.receiver.is_a?(Prism::SelfNode) }
          raise error(result, 'expected eval to define methods on self')
        end

        definitions.map { |node| [file, node.copy(receiver: nil, operator_loc: nil)] }
      end

      private

      def statements(node)
        return unless node

        node.body.each do |stmt|
          case stmt
          when Prism::InstanceVariableWriteNode
            rhs = stmt.value
            @fields[stmt.name] = if rhs.is_a?(Prism::LocalVariableReadNode)
                                   @locals.fetch(rhs.name, UNKNOWN)
                                 else
                                   expression(rhs).call(@locals)
                                 end
          when Prism::IfNode
            selected = branch(stmt)
            return selected if selected
          when Prism::CallNode
            return stmt if stmt.receiver.nil? && stmt.name == :eval && !stmt.block

            raise error(stmt, 'unsupported call before eval')
          else raise error(stmt, "unsupported statement before eval: #{stmt.type}")
          end
        end
        nil
      end

      def branch(node)
        return statements(node.statements) if expression(node.predicate).call(@locals)

        other = node.subsequent
        other.is_a?(Prism::IfNode) ? branch(other) : statements(other&.statements)
      end

      def source(node)
        args = node.arguments&.arguments || []
        unless args.size.between?(1, 3) && (args.one? || args[1].is_a?(Prism::NilNode)) &&
               (args.size < 3 || args[2].is_a?(Prism::StringNode))
          raise error(node, 'expected eval(source) with optional nil binding and literal filename')
        end

        text = expression(args.first).call(@locals)
        raise error(node, 'expected a String for eval') unless text.is_a?(String)

        text
      end

      def expression(node)
        return super unless node.is_a?(Prism::InstanceVariableReadNode)

        value = @fields.fetch(node.name, UNKNOWN)
        raise error(node, "unknown expansion field #{node.name}") if value.equal?(UNKNOWN)

        literal(value)
      end

      def call(node)
        return super unless node.receiver && !node.block && !node.safe_navigation?

        receiver = expression(node.receiver)
        args = (node.arguments&.arguments || []).map { expression(it) }
        ->(env) { invoke(node, receiver.call(env), args.map { it.call(env) }) }
      end

      def invoke(node, receiver, args)
        return receiver.fetch(node.name) if receiver.is_a?(Hash) && args.empty? && receiver.key?(node.name)

        @spec.calls.each do |method|
          next unless method.name == node.name

          case method
          when Method
            next unless receiver.equal?(method.receiver)
          when UnboundMethod
            next unless receiver.instance_of?(method.owner)

            method = method.bind(receiver)
          end
          return method.call(*args)
        end
        return unary(node, receiver) if args.empty?
        return binary(node, node.name, receiver, args.first) if args.one?

        raise error(node, "unsupported expansion call #{node.name}")
      end
    end
  end
end
