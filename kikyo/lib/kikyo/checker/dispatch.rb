# frozen_string_literal: true

module Kikyo
  class Checker
    # A dispatcher is ordinary IR so arena, error and escape analysis see
    # every possible call. No indirect function pointers are needed.
    module Dispatch
      private

      def dispatch_call(receiver, name, args, node)
        return instance_call(IR::Variant.new(receiver, receiver.records.first, node), name, args, node) if receiver.is_a?(IR::Narrowed) && receiver.records.one?

        union = receiver.type
        function = @dispatchers[[union, name, args.size]] ||= dispatcher(union, name, args.size, node)
        method = function.decl
        params = method.params.drop(1)
        raise error(node, "#{union}##{name} takes #{params.size} arguments") unless args.size == params.size

        values = args.zip(params).map { |arg, (_, type)| value(arg, type) }
        IR::Call.new(method, nil, [receiver, *values], node)
      end

      def dispatcher(union, name, count, node)
        methods = union.variants.map do |variant|
          method = variant.klass.methods[name]
          raise error(node, "no public translated method #{variant}##{name}") unless method.is_a?(Program::MethodDecl) && method.instance? && !method.private

          with_defaults(method, count)
        end
        first = methods.first
        unless methods.all? { it.params.map(&:last) == first.params.map(&:last) && it.return_type == first.return_type }
          raise error(node, "incompatible signatures for #{union}##{name}")
        end

        params = [[:receiver, union], *first.params.each_with_index.map { |(_, type), i| [:"arg#{i}", type] }]
        decl = Program::MethodDecl.new(name: :"dispatch_#{name}", namespace: first.namespace, kind: :module, params:,
                                       return_type: first.return_type, node: first.node, file: first.file, doc: [], private: false)
        decl.source_path = first.source_path
        decl.generated_name = "#{union.stem}_dispatch_#{Names.snake(name.to_s.delete_suffix('?').delete_suffix('!'))}"
        decl.generated_name = "#{decl.c_name}_arity_#{count}" if methods.any? { @default_targets.key?(it) }
        locals = params.map { |key, type| IR::Local.new(key, type, key.to_s) }
        receiver, *args = locals.map { IR::LocalRef.new(it, first.node) }
        arms = union.variants.zip(methods).map do |variant, target|
          instance = IR::Variant.new(receiver, variant, first.node)
          call = IR::Call.new(target, instance, args, first.node)
          statement = first.return_type == Types::VOID ? IR::Perform.new(call, first.node) : IR::Return.new(call, first.node)
          [[tag_of(union, variant, first.node)], [statement]]
        end
        body = [IR::Case.new(IR::Tag.new(receiver, first.node), arms, [], first.node)]
        IR::Function.new(decl:, params: locals, body:, locals:)
      end
    end
  end
end
