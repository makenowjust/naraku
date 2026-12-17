# frozen_string_literal: true

module Kikyo
  class Checker
    module Assignments
      private

      # A base constructor can finish with nil fields that only acquire
      # storage in a subclass. Skip those writes if the subclass immediately
      # initializes every such field after super without reading self.
      def nil_initializer?(node)
        names = []
        tail = node
        while tail.is_a?(Prism::InstanceVariableWriteNode)
          names << tail.name.to_s.delete_prefix('@').to_sym
          tail = tail.value
        end
        return true if names.all? { @ns.nil_fields.include?(it) }
        return false unless @method.initializer? && @method.owner != @ns && names.all? { @method.owner.nil_fields.include?(it) }

        body = @ns.methods.fetch(:initialize).node.body.body
        return false unless body.first.is_a?(Prism::ForwardingSuperNode) && @method.node.body.body.last.equal?(node)

        missing = names.reject { @ns.nil_fields.include?(it) }
        body.drop(1).each do |write|
          break unless write.is_a?(Prism::InstanceVariableWriteNode)

          rhs = write.value
          break unless rhs.is_a?(Prism::IntegerNode) || (rhs.is_a?(Prism::CallNode) && rhs.name == :new &&
            rhs.receiver.is_a?(Prism::ConstantReadNode) && !rhs.arguments && !rhs.block)

          missing.delete(write.name.to_s.delete_prefix('@').to_sym)
        end
        missing.empty?
      end

      # Evaluate a chained assignment once, from the innermost write out.
      def variable_writes(node)
        # Distribute a field write over a ternary with a nested assignment.
        # Only the selected arm may perform the inner write.
        if node.is_a?(Prism::InstanceVariableWriteNode) && ternary?(node.value)
          choice = node.value
          arms = [choice.statements, choice.subsequent.statements]
          if arms.all? { it.body.one? } && arms.any? { it.body.first.is_a?(Prism::InstanceVariableWriteNode) }
            yes, no = arms.map { it.copy(body: [node.copy(value: it.body.first)]) }
            return [if_statement(choice.copy(statements: yes, subsequent: choice.subsequent.copy(statements: no)))]
          end
        end
        if node.is_a?(Prism::InstanceVariableWriteNode)
          tail = node
          tail = tail.value while tail.is_a?(Prism::InstanceVariableWriteNode)
          if tail.is_a?(Prism::NilNode)
            return [] if nil_initializer?(node)

            if node.value != tail
              return statement(node.value) + statement(node.copy(value: tail)) unless nil_initializer?(node.value)

              node = node.copy(value: tail)
            end
          end
        end

        inner = []
        case node.value
        when Prism::IfNode
          if (pair = predicate_write(node.value.predicate))
            assignment, test = pair
            inner << assignment
            assigned = choice(node.value, nil, test)
          end
        when Prism::CallNode
          if node.value.attribute_write?
            inner, assigned = node.value.name == :[]= ? indexed_write_value(node.value) : attribute_write_value(node.value)
          end
        when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode,
             Prism::LocalVariableOperatorWriteNode, Prism::InstanceVariableOperatorWriteNode
          inner = statement(node.value)
          raise error(node, 'cannot chain an omitted field assignment') if inner.empty?

          assigned = assigned_value(inner.last)
        end
        if node.is_a?(Prism::LocalVariableWriteNode)
          inner << local_write(node, assigned)
        else
          field = field_of(node.name, node)
          rhs = assigned ? coerce(assigned, field.type, node.value) : value(node.value, field.type)
          inner << IR::Assign.new(IR::FieldTarget.new(field, node), rhs, node)
        end
      end

      def attribute_operator_write(node)
        raise error(node, '&. is out of the subset') if node.safe_navigation?

        base = expression(node.receiver)
        klass = base.type.klass if base.type.is_a?(Types::Instance)
        field = klass&.fields&.[](node.read_name)
        unless field&.reader && field.writer && !klass.methods.key?(node.write_name)
          raise error(node, 'operator assignment needs a readable and writable field')
        end

        # Evaluate the receiver once and read the previous value before the RHS.
        writes = []
        receiver = capture_assignment(writes, base, 'receiver', node)
        previous = capture_assignment(writes, IR::InstanceField.new(receiver, field, node), 'previous', node)
        target = IR::InstanceFieldTarget.new(receiver, field, node)
        writes << IR::Assign.new(target, operator_value(previous, node), node)
      end

      def attribute_write_value(node)
        write = call_statement(node).first
        raise error(node, 'a chained attribute assignment needs a field writer') unless write.is_a?(IR::Assign) && write.target.is_a?(IR::InstanceFieldTarget)

        writes = []
        receiver = capture_assignment(writes, write.target.instance, 'receiver', node)
        assigned = capture_assignment(writes, write.value, 'assigned', node)
        writes << IR::Assign.new(IR::InstanceFieldTarget.new(receiver, write.target.field, node), assigned, node)
        [writes, assigned]
      end

      # Capture the receiver and index before evaluating the value. Ruby
      # returns that value even when the receiver changes during the call.
      def indexed_write_value(node)
        write = call_statement(node).first
        raise error(node, 'a chained indexed assignment needs an array') unless write.is_a?(IR::Assign) && write.target.is_a?(IR::ElementTarget)

        writes = []
        array, index, assigned = [write.target.array, write.target.index, write.value].zip(%w[items index assigned]).map do |expr, name|
          capture_assignment(writes, expr, name, node)
        end
        writes << IR::Assign.new(IR::ElementTarget.new(array, index, node), assigned, node)
        [writes, assigned]
      end

      def capture_assignment(writes, expr, name, node)
        local = declare_hidden(expr.type, name)
        writes << IR::Assign.new(IR::LocalTarget.new(local, node), expr, node)
        IR::LocalRef.new(local, node)
      end

      def assigned_value(write)
        # Both branches of a distributed write end at the same field.
        return assigned_value(write.then_body.last) if write.is_a?(IR::If)

        target = write.target
        case target
        when IR::LocalTarget then IR::LocalRef.new(target.local, write.node)
        when IR::FieldTarget then IR::FieldRef.new(target.field, write.node)
        end
      end

      def local_write(node, assigned = nil)
        annotated, type_file, line = @program.signature_store.local_type(@file, node, @ns)
        existing = (@scopes[-1 - node.depth] || {})[node.name]
        if existing
          raise error(node, "the type of #{node.name} is given where it is first written") if annotated

          rhs = assigned ? coerce(assigned, existing.type, node.value) : value(node.value, existing.type)
          assigned(existing, node)
          return IR::Assign.new(IR::LocalTarget.new(existing, node), rhs, node)
        end

        if annotated
          type = @program.resolve_type(annotated, @method.owner, type_file, line)
          rhs = assigned ? coerce(assigned, type, node.value) : value(node.value, type)
        else
          rhs = assigned || expression(node.value)
          type = rhs.type
          raise error(node, "the type of #{node.name} is not known: #: TYPE") if type.is_a?(Types::Literal) || type == Types::VOID
        end
        local = declare(node.name, type, @scopes[-1 - node.depth])
        IR::Assign.new(IR::LocalTarget.new(local, node), rhs, node)
      end

      def element_of_target(target, node)
        case target
        when IR::ElementTarget then IR::Element.new(target.array, target.index, :index, node)
        when IR::MemberTarget then IR::Member.new(target.base, target.field, node)
        end
      end

      def field_of(name, node)
        raise error(node, "an instance variable is of an instance method: #{name}") unless @method.instance?

        @ns.fields[name.to_s.delete_prefix('@').to_sym] or raise error(node, "#{name} is not declared: # @rbs #{name}: TYPE")
      end

      def index_target(receiver_node, args, node)
        raise error(node, 'an index of the subset is one value') unless args.size == 1

        receiver = checked_array(expression(receiver_node), node)
        case receiver.type
        when Types::Array then IR::ElementTarget.new(mutable(receiver, :[]=, node), value(args[0], Types::USIZE), node)
        when Types::Tuple
          raise error(node, 'a range of the C API is a Range of Ruby, whose ends are not written') if receiver.type == @program.project.bindings.range

          IR::MemberTarget.new(place(receiver, node), tuple_field(receiver.type, args[0]), node)
        else raise error(node, "an assignment by index to #{receiver.type}")
        end
      end

      # A tuple or a Struct is a value in C, so a field is written only in its place, not in a copy in a local,
      # but in a local of a Struct of its own in a method of `@kikyo no_arena` (`written_structs`).
      def place(base, node)
        case base
        when IR::Element, IR::FieldRef then base
        when IR::Member then place(base.base, node) && base
        when IR::LocalRef
          unless @method.no_arena && base.type.is_a?(Types::Record)
            raise error(node, 'a field is written in an element of an array or an instance variable, not in a copy')
          end

          raise error(node, "the fields of the parameter #{base.local.name} are written") if @params.include?(base.local)

          @written_structs << base.local unless @written_structs.include?(base.local)
          base
        else raise error(node, 'a field is written in an element of an array or an instance variable, not in a copy')
        end
      end

      def tuple_field(type, index_node)
        unless index_node.is_a?(Prism::IntegerNode) && index_node.value.between?(0, type.fields.size - 1)
          raise error(index_node, "an index of the tuple #{type} is a literal from 0 to #{type.fields.size - 1}")
        end

        type.fields[index_node.value]
      end

      def indexed_field(klass, args, node)
        index = args.first
        fields = klass.indexed_fields
        unless args.one? && index.is_a?(Prism::IntegerNode) && index.value.between?(0, fields.size - 1)
          raise error(node, "an index of #{klass.name} is a literal from 0 to #{fields.size - 1}")
        end

        klass.fields.fetch(fields[index.value])
      end

      def instance_index_write(receiver, args, node)
        if receiver.type.is_a?(Types::Instance) && receiver.type.klass.indexed_fields
          klass = receiver.type.klass
          field = indexed_field(klass, args.take(1), node)
          target = IR::InstanceFieldTarget.new(receiver, field, node)
          return [IR::Assign.new(target, value(args.last, field.type), node)]
        end
        return [IR::Perform.new(index_setter(receiver, args, node), node)] unless args.last.is_a?(Prism::LocalVariableWriteNode)

        # Preserve receiver and index before the nested local assignment.
        writes = []
        base = capture_assignment(writes, receiver, 'receiver', node)
        call = index_setter(base, args, node) do |type, arg|
          next capture_assignment(writes, value(arg, type), 'index', node) if arg.equal?(args.first)

          writes << local_write(arg)
          coerce(assigned_value(writes.last), type, arg)
        end
        writes << IR::Perform.new(call, node)
      end

      def index_setter(receiver, args, node, &)
        return instance_call(receiver, :[]=, args, node, &) if receiver.type.is_a?(Types::Instance)

        builtin_call(builtin_signature(receiver.type, :[]=, args.size, node), receiver, args, node, &)
      end

      def instance_field_write(instance, node)
        klass = instance.type.klass
        field = klass.fields[node.name.to_s.delete_suffix('=').to_sym]
        raise error(node, "#{klass.name}##{node.name} is not a writer of an attribute") unless field&.writer

        target = IR::InstanceFieldTarget.new(instance, field, node)
        IR::Assign.new(target, value(node.arguments.arguments[0], field.type), node)
      end
    end
  end
end
