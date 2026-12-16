# frozen_string_literal: true

module Kikyo
  class Program
    # Collect a closed method set before resolving the RBS aliases that
    # depend on it. Only literal bindings and typed fields are eligible.
    module MethodSets
      private

      def inferred_targets(spec)
        targets = spec.from.flat_map do |owner, name|
          ns = @namespaces.fetch(owner)
          node = @method_sources.fetch([owner, name])
          calls = []
          node.body.breadth_first_search do |child|
            calls << child if child.is_a?(Prism::CallNode) && child.name == spec.call
            false
          end
          calls.sort_by { it.location.start_offset }.flat_map do |call|
            argument = call.arguments.arguments.fetch(spec.argument)
            if argument.is_a?(Prism::LocalVariableReadNode)
              writes = node.body.body.grep(Prism::LocalVariableWriteNode).select { it.name == argument.name }
              argument = writes.first.value if writes.one? && writes.first.location.start_offset < call.location.start_offset
            end
            choices = if argument.is_a?(Prism::IfNode) && argument.subsequent.is_a?(Prism::ElseNode)
                        [argument.statements.body.last, argument.subsequent.statements.body.last]
                      else
                        [argument]
                      end
            choices.grep_v(Prism::NilNode).map { binding_target(ns, it, spec.offsets) }
          end
        end
        targets.concat(spec.extra.map { Types::MethodTarget.key(it) }).uniq
      end

      def binding_target(ns, node, offsets)
        if node.is_a?(Prism::InstanceVariableReadNode)
          type = binding_field(ns, node)
          return Types::ArrayTarget.new(type, offsets.fetch([ns.name, node.name], 0), false) if type.is_a?(Types::Array)
        elsif node.is_a?(Prism::CallNode) && node.name == :method && !node.block
          args = node.arguments&.arguments || []
          if args.one? && args.first.is_a?(Prism::SymbolNode)
            operation = args.first.unescaped.to_sym
            receiver = node.receiver
            return [ns.name, operation, false] if !receiver || receiver.is_a?(Prism::SelfNode)

            if receiver.is_a?(Prism::InstanceVariableReadNode)
              type = binding_field(ns, receiver)
              return [type.klass.name, operation, false] if type.is_a?(Types::Instance)
              return Types::ArrayTarget.new(type, 0, true) if type.is_a?(Types::Array) && operation == :[]=
            end
          end
        end
        raise Error.at(ns.file.path, node, "cannot infer method binding from #{node.slice}")
      end

      def binding_field(ns, node)
        name = node.name.to_s.delete_prefix('@').to_sym
        ns = ns.superclass while ns.superclass && !ns.fields.key?(name)
        field = ns.fields.fetch(name)
        rbs, file = field.type
        resolve_type(rbs, ns, file, field.line)
      end
    end
  end
end
