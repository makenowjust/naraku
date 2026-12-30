# frozen_string_literal: true

module Kikyo
  class Checker
    # A dispatcher is ordinary IR so arena, error and escape analysis see
    # every possible call. No indirect function pointers are needed.
    module Dispatch
      private

      def bound_method(node, args, union)
        raise error(node, 'method needs one literal symbol') unless args.one? && args.first.is_a?(Prism::SymbolNode)

        if (names = constant_name(node.receiver))
          klass = @program.lookup_namespace(names, @method.owner)
          variant = Types::MethodTarget.new(klass, args.first.unescaped.to_sym, true)
          raise error(node, "unregistered class method #{node.slice}") unless union.variants.include?(variant)

          return IR::ToUnion.new(IR::NilLit.new(Types::Optional.new(Types::Instance.new(klass)), node), union, variant, node)
        end

        receiver = if !node.receiver || node.receiver.is_a?(Prism::SelfNode)
                     raise error(node, 'method needs an instance') unless @method.instance?

                     IR::SelfRef.new(Types::Instance.new(@ns), node)
                   else
                     expression(node.receiver)
                   end
        if receiver.type.is_a?(Types::Array) && args.first.unescaped == '[]='
          mutable(receiver, :[]=, node)
          target = union.variants.grep(Types::ArrayTarget).find { it.writer && it.array == receiver.type }
          raise error(node, "no array writer for #{receiver.type} in #{union}") unless target

          return IR::ToUnion.new(receiver, union, target, node)
        end
        raise error(node, 'method needs a concrete instance') unless receiver.type.is_a?(Types::Instance)

        klass = receiver.type.klass
        raise error(node, 'method is overridden') if klass.methods.key?(:method)

        operation = args.first.unescaped.to_sym
        variant = Types::MethodTarget.new(klass, operation, false)
        raise error(node, "#{klass.name}##{operation} is not in #{union}") unless union.variants.include?(variant)

        IR::ToUnion.new(receiver, union, variant, node)
      end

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

      def array_dispatch(instance, args, result, node)
        index = args.first
        raise error(node, 'array dispatch requires an unsigned index') unless index&.type.is_a?(Types::Int) && !index.type.signed?

        if instance.record.writer
          unless args.size == 2 && args.last.type == instance.type.elem && result == Types::VOID
            raise error(node, 'array writer requires an index, an element and a void return type')
          end

          return IR::Assign.new(IR::ElementTarget.new(instance, index, node), args.last, node)
        end
        elem = instance.type.elem
        inner = elem.is_a?(Types::Optional) ? elem.inner : elem
        unless args.one? && result.is_a?(Types::Int) && inner.is_a?(Types::Int) && result.include?(inner.range)
          raise error(node, 'array dispatch requires an unsigned index and a compatible integer result')
        end

        offset = instance.record.offset
        index = integer_operation(:-, index, int_literal(offset, index.type, node), node) if offset.positive?
        item = IR::Element.new(instance, index, :checked, node)
        item = IR::Unwrap.new(item, node) if elem.is_a?(Types::Optional)
        IR::Return.new(coerce(item, result, node), node)
      end

      def dispatcher(union, name, count, node)
        methods = union.variants.filter_map do |variant|
          next if variant.is_a?(Types::ArrayTarget)

          operation = union.methods? ? variant.operation : name
          method = variant.klass.methods[operation]
          instance = !union.methods? || !variant.singleton
          unless method.is_a?(Program::MethodDecl) && method.instance? == instance && !method.private
            raise error(node, "no public translated method #{variant.klass.name}##{operation}")
          end

          with_defaults(method, count)
        end
        first = methods.first or raise error(node, 'array dispatch needs a method signature')
        unless methods.all? { it.params.map(&:last) == first.params.map(&:last) && it.return_type == first.return_type }
          raise error(node, "incompatible signatures for #{union}##{name}")
        end

        params = [[:receiver, union], *first.params.each_with_index.map { |(_, type), i| [:"arg#{i}", type] }]
        decl = Program::MethodDecl.new(name: :"dispatch_#{name}", namespace: first.namespace, kind: :module, params:,
                                       return_type: first.return_type, node: first.external ? node : first.node,
                                       file: first.external ? @file : first.file, doc: [], private: false)
        decl.source_path = first.external ? @method.source_path : first.source_path
        decl.generated_name = "#{union.stem}_dispatch_#{union.methods? ? 'call' : first.c_suffix}"
        decl.generated_name = "#{decl.c_name}_arity_#{count}" if methods.any? { @default_targets.key?(it) }
        locals = params.map { |key, type| IR::Local.new(key, type, key.to_s) }
        receiver, *args = locals.map { IR::LocalRef.new(it, first.node) }
        targets = methods.each
        arms = union.variants.map do |variant|
          instance = IR::Variant.new(receiver, variant, first.node)
          statement = if variant.is_a?(Types::ArrayTarget)
                        array_dispatch(instance, args, first.return_type, node)
                      else
                        target = targets.next
                        call = IR::Call.new(target, target.instance? ? instance : nil, args, first.node)
                        first.return_type == Types::VOID ? IR::Perform.new(call, first.node) : IR::Return.new(call, first.node)
                      end
          [[tag_of(union, variant, first.node)], [statement]]
        end
        body = arms.one? ? arms.first.last : [IR::Case.new(IR::Tag.new(receiver, first.node), arms, [], first.node)]
        IR::Function.new(decl:, params: locals, body:, locals:)
      end
    end
  end
end
