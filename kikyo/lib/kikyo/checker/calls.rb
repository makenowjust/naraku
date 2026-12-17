# frozen_string_literal: true

module Kikyo
  class Checker
    module Calls
      private

      def call(node, expected)
        check_call_shape(node)
        name = node.name
        args = node.arguments&.arguments || []
        special = call_pattern(node, args, expected)
        return special if special
        return self_call(node, args, expected) unless node.receiver

        api = c_api_of(node.receiver)
        return c_api_call(api, node) if api
        return constant_call(node, args, expected) if constant_receiver?(node.receiver)

        if name == :freeze
          raise error(node, 'freeze takes no arguments') unless args.empty?

          return freeze(node, expected)
        end

        # An array literal on the left of `+` takes the type of the sum.
        receiver =
          if name == :[] && args.one? && constant_name(node.receiver)
            constant(node.receiver, indexed: true)
          else
            expression(node.receiver, name == :+ && expected.is_a?(Types::Array) ? Types.thawed(expected) : nil)
          end
        if receiver.is_a?(IR::ConstRef) && receiver.const.is_a?(Program::StaticTable) && receiver.const.key
          return IR::Element.new(receiver, value(args.first, receiver.const.key), :index, node)
        end

        receiver = checked_array(receiver, node) if name == :[]
        host = host_call(receiver, node)
        return host if host
        return map_array(receiver, args, node, expected) if name == :map && receiver.type.is_a?(Types::Array)

        if (signature = builtin_signature(receiver.type, name, args.size, node))
          return builtin_call(signature, receiver, args, node)
        end

        operator = operator_call(receiver, name, args, node)
        return operator if operator

        receiver_call(receiver, name, args, node)
      end

      def constant_receiver?(receiver)
        return false unless receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)

        !@program.lookup(constant_name(receiver), @method.owner, :constants)
      end

      def receiver_call(receiver, name, args, node)
        if name == :nil? && receiver.type.is_a?(Types::Optional)
          raise error(node, 'nil? takes no arguments') unless args.empty?

          return IR::Not.new(IR::Present.new(receiver, node), node)
        end
        if name == :is_a? && (union = union_of(receiver.type))
          raise error(node, 'is_a? takes a class') unless args.size == 1

          return IR::IsA.new(receiver, class_of(args[0], union), node)
        end
        # `dup` of a value that C copies.
        return receiver if name == :dup && args.empty? && (receiver.type.is_a?(Types::Tuple) || receiver.type.is_a?(Types::Record))

        case receiver.type
        when Types::Array then array_call(receiver, name, args, node)
        when Types::Opaque
          raise error(node, "an object of the C API (#{receiver.type}) has no methods: it is passed to the functions of the C " \
                            'API, and C.NAME_t(object) reads its struct')
        when Types::Instance then instance_call(receiver, name, args, node)
        when Types::Record
          if receiver.type.extern
            return c_field(receiver, args, node) if name == :[]
            return c_merge(receiver, args, node) if name == :merge

            raise error(node, "a struct of the C API (#{receiver.type.c}) is a Hash: struct[:name] reads a field, and " \
                              'struct.merge(name: value) makes another')
          end
          raise error(node, "#{receiver.type} has no member #{name}") unless args.empty? && receiver.type.fields.include?(name)

          IR::Member.new(receiver, name, node)
        when Types::Tuple
          if args.empty? && %i[first last].include?(name)
            return IR::Member.new(receiver, name == :first ? receiver.type.fields.first : receiver.type.fields.last, node)
          end

          range_by_first_and_last(receiver.type, node)
          raise error(node, "a tuple is read by a literal index: #{name}") unless name == :[] && args.size == 1

          IR::Member.new(receiver, tuple_field(receiver.type, args[0]), node)
        when Types::Int, Types::Literal
          raise error(node, "a method of an integer out of the subset: #{name}")
        when Types::Str then string_call(name, node)
        when Types::Union
          return dispatch_call(receiver, name, args, node) if receiver.type.instances?

          if receiver.type.methods?
            raise error(node, 'a bound method supports call or []') unless %i[call []].include?(name)

            if name == :call && receiver.type.variants.grep(Types::ArrayTarget).any? { !it.writer }
              raise error(node, 'an array and method union only supports []')
            end

            return dispatch_call(receiver, :call, args, node)
          end

          variant_field(receiver, name, args, node)
        when @program.project.bindings.error
          raise error(node, "a method of #{@program.project.bindings.error&.name} out of the subset: #{name}") unless name == :code && args.empty?

          IR::ExceptionCode.new(receiver, @program.c_api.error_type, node)
        else raise error(node, "a method of #{receiver.type} out of the subset: #{name}")
        end
      end

      def string_call(name, node)
        case name
        when :<< then raise error(node, '<< of a String of the subset is a statement')
        when :byteslice
          raise error(node, 'byteslice of the subset is an argument of bytes of a function of the C API (a view of them)')
        else raise error(node, "a method of a String out of the subset: #{name}")
        end
      end

      def split_keywords(args, node)
        return [args, {}] unless args.last.is_a?(Prism::KeywordHashNode)

        keywords = args.last.elements.to_h do |assoc|
          raise error(node, 'a keyword of the subset is name: value') unless assoc.is_a?(Prism::AssocNode) && assoc.key.is_a?(Prism::SymbolNode)

          [assoc.key.unescaped.to_sym, assoc.value]
        end
        [args[...-1], keywords]
      end

      def instance_call(receiver, name, args, node)
        klass = receiver.type.klass
        return IR::InstanceField.new(receiver, indexed_field(klass, args, node), node) if name == :[] && klass.indexed_fields

        field = klass.fields[name]
        if field&.reader
          raise error(node, "#{klass.name}##{name} takes no arguments") unless args.empty?

          return IR::InstanceField.new(receiver, field, node)
        end
        method = klass.methods[name]
        raise error(node, "#{klass.name}##{name} is Ruby only (@kikyo skip)") if method.is_a?(Program::Skipped)
        raise error(node, "unknown method #{klass.name}##{name}") unless method&.instance? && !method.private

        method = with_defaults(method, args.size)
        raise error(node, "#{klass.name}##{name} takes #{method.params.size} arguments") unless args.size == method.params.size

        values = args.zip(method.params).map do |arg, (_, type)|
          next yield(type, arg) if block_given?

          name == :[] && args.one? ? index_value(arg, type) : value(arg, type)
        end
        IR::Call.new(method, receiver, values, node)
      end

      def super_call(node)
        raise error(node, 'super with a block is outside the subset') if node.block

        parent = @method.owner.superclass
        target = parent&.methods&.[](@method.name)
        raise error(node, "no translated super method for #{@method}") unless @method.instance? && target.is_a?(Program::MethodDecl) && target.instance?

        raise error(node, 'super cannot call an external method with a different receiver layout') if target.external

        callee = @super_methods[[@ns, target]] ||= begin
          copy = target.specialize(@ns, ancestor: true)
          @pending_methods << copy
          copy
        end
        args =
          if node.is_a?(Prism::ForwardingSuperNode)
            raise error(node, "super forwards #{@params.size} arguments to #{target}") unless @params.size == target.params.size

            @params.zip(target.params).map { |local, (_, type)| coerce(local_read(local, node), type, node) }
          else
            supplied = node.arguments&.arguments || []
            callee = with_defaults(callee, supplied.size)
            call_args(callee, supplied, node)
          end
        IR::Call.new(callee, nil, args, node)
      end

      def self_call(node, args, expected)
        case node.name
        when :raise, :loop then raise error(node, "#{node.name} is a statement")
        end
        direct_call(@ns, node, args, expected)
      end

      def direct_call(owner, node, args, expected)
        name = node.receiver ? "#{owner.name}.#{node.name}" : node.name
        method = owner.methods[node.name]
        raise error(node, "unknown method #{name}") unless method
        raise error(node, "#{name} is Ruby only (@kikyo skip)") if method.is_a?(Program::Skipped)
        return c_function_call(method, args, node, expected) if method.is_a?(Program::CFunctionMethod)

        if node.receiver
          raise error(node, "#{method} is an instance method") if method.instance?
        elsif @method.instance? != method.instance?
          raise error(node, "#{method} is called without its receiver from #{@method}")
        end

        method = with_defaults(method, args.size)
        IR::Call.new(method, nil, call_args(method, args, node), node)
      end

      def call_args(method, args, node)
        raise error(node, "#{method} takes #{method.params.size} arguments, not #{args.size}") unless args.size == method.params.size

        args.zip(method.params).map { |arg, (_, type)| value(arg, type) }
      end

      def constant_call(node, args, expected)
        names = constant_name(node.receiver)
        if names == %w[Array] && node.name == :new
          return block_array(args, node, expected) if node.block
          raise error(node, 'Array.new of the subset takes the size and a value, or the size and a block') unless args.size == 2

          type = expected.is_a?(Types::Array) ? Types.thawed(expected) : nil
          fill = expression(args[1], type&.elem)
          type ||= Types::Array.new(fill.type)
          raise error(node, 'the elements of Array.new need their type') if fill.type.is_a?(Types::Literal) && !expected

          return IR::FilledArray.new(type, value(args[0], Types::USIZE), coerce(fill, type.elem, node), node)
        end
        if names == %w[Set] && node.name == :new
          raise error(node, "Set.new needs its type from where it goes (#{expected || 'unknown'})") unless expected.is_a?(Types::Set)
          raise error(node, 'Set.new of the subset takes no arguments; add the members') unless args.empty?

          return IR::NewMap.new(type: expected, node:)
        end
        if node.name == :new && (record = @program.lookup(names, @method.owner, :records)).is_a?(Types::Record)
          raise error(node, "#{record} takes #{record.fields.size} values") unless args.size == record.fields.size

          return IR::Compose.new(record, args.zip(record.types).map { |v, t| value(v, t) }, node)
        end

        target = @program.lookup_namespace(names, @method.owner) or raise error(node, "unknown module #{names.join('::')}")
        raise error(node, "#{target.name} is Ruby only (@kikyo skip)") if target.skipped

        if node.name == :new && target.class? && !target.methods.key?(:new)
          raise error(node, 'external classes need an explicit self.new') if target.external

          return new_instance(target, args, node)
        end

        direct_call(target, node, args, expected)
      end

      def index_value(index, type)
        return value(index, type) unless index.is_a?(Prism::InstanceVariableWriteNode) && type.is_a?(Types::Int)

        field = field_of(index.name, index)
        target = IR::FieldTarget.new(field, index)
        written = IR::AssignedIndex.new(target, value(index.value, field.type), index)
        coerce(written, type, index)
      end

      def new_instance(klass, args, node)
        init = klass.methods[:initialize]
        init = nil unless init.is_a?(Program::MethodDecl)
        # Only project a tuple directly when repeating the read cannot
        # duplicate a call or observe a mutation by an earlier argument.
        members = []
        if args.last.is_a?(Prism::SplatNode)
          splat = args.last
          args = args[0...-1]
          tuple = expression(splat.expression)
          raise error(splat, 'a constructor splat needs a tuple') unless tuple.type.is_a?(Types::Tuple) && (IR.stable_read?(tuple) || tuple.is_a?(IR::Call))

          members = tuple.type.fields.map { IR::Member.new(tuple, it, splat) }
        end
        count = args.size + members.size
        init = with_defaults(init, count) if init
        params = init ? init.params : []
        raise error(node, "#{klass.name}.new takes #{params.size} arguments") unless count == params.size

        values = args.zip(params).map { |arg, (_, type)| value(arg, type) }
        unless members.empty?
          raise error(node, 'store arguments before a tuple splat in locals') unless values.all? { IR.stable_read?(it) }

          members.zip(params.drop(args.size)) do |item, (_, type)|
            raise error(node, 'store a tuple requiring conversion in a local before splatting') if tuple.is_a?(IR::Call) && type != item.type

            values << coerce(item, type, item.node)
          end
        end
        IR::NewInstance.new(Types::Instance.new(klass), init, values, node)
      end
    end
  end
end
