# frozen_string_literal: true

module Kikyo
  class Checker
    module Statements
      private

      def statement(node)
        case node
        when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode then variable_writes(node)
        when Prism::LocalVariableOperatorWriteNode
          local = lookup_local(node.name, node.depth, node)
          rhs = operator_value(IR::LocalRef.new(local, node), node)
          assigned(local, node)
          [IR::Assign.new(IR::LocalTarget.new(local, node), rhs, node)]
        when Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode
          field = field_of(node.name, node)
          raise error(node, "logical assignment requires a boolean field: #{node.name}") unless field.type == Types::BOOL

          test = IR::FieldRef.new(field, node)
          test = IR::Not.new(test, node) if node.is_a?(Prism::InstanceVariableOrWriteNode)
          rhs = expression(node.value, field.type)
          branch = []
          if rhs.is_a?(IR::ArrayMutation) && rhs.operation != :set
            # Mutators return the receiver, which is truthy even when empty.
            branch << IR::Perform.new(rhs, node)
            rhs = IR::BoolLit.new(true, node)
          end
          branch << IR::Assign.new(IR::FieldTarget.new(field, node), coerce(rhs, field.type, node.value), node)
          [IR::If.new(test, branch, [], node)]
        when Prism::InstanceVariableOperatorWriteNode
          field = field_of(node.name, node)
          [IR::Assign.new(IR::FieldTarget.new(field, node), operator_value(IR::FieldRef.new(field, node), node), node)]
        when Prism::CallOperatorWriteNode then attribute_operator_write(node)
        when Prism::IndexOperatorWriteNode
          target = index_target(node.receiver, node.arguments&.arguments || [], node)
          [IR::Assign.new(target, operator_value(element_of_target(target, node), node), node)]
        when Prism::IndexOrWriteNode then [map_cache(node)]
        when Prism::MultiWriteNode
          return [multi_write(node)] if node.value.is_a?(Prism::ArrayNode)

          api = node.value.is_a?(Prism::CallNode) && c_api_of(node.value.receiver)
          api ? c_results(node, api) : tuple_write(node)
        when Prism::IfNode then conditional_assignment(node) || [if_statement(node)]
        when Prism::UnlessNode
          raise error(node, 'unless with else is out of the subset') if node.else_clause

          cond = condition(node.predicate)
          [IR::If.new(IR::Not.new(cond, node), narrowed(false_facts_of(cond)) { body(node.statements) }, [], node)]
        when Prism::CaseNode then [case_statement(node)]
        when Prism::WhileNode, Prism::UntilNode then [while_statement(node)]
        when Prism::BreakNode, Prism::NextNode
          raise error(node, "#{node.type == :break_node ? 'break' : 'next'} out of a loop") if @loops.zero?
          raise error(node, 'break and next of the block of map or Array.new are out of the subset') if @loops == @loop_floor
          raise error(node, 'break and next take no value') if node.arguments

          [node.is_a?(Prism::BreakNode) ? IR::Break.new(node) : IR::Next.new(node)]
        when Prism::ReturnNode then [return_statement(node)]
        when Prism::SuperNode, Prism::ForwardingSuperNode then [IR::Perform.new(super_call(node), node)]
        when Prism::CallNode then call_statement(node)
        when Prism::ParenthesesNode then body(node.body)
        else raise error(node, "a statement out of the subset: #{node.type}")
        end
      end

      def return_statement(node)
        args = node.arguments&.arguments || []
        if @method.return_type == Types::VOID
          raise error(node, "#{@method.name} returns no value") unless args.empty?

          return IR::Return.new(nil, node)
        end
        type = @method.return_type
        if args.size > 1 && type.is_a?(Types::Tuple) && args.size == type.types.size
          values = args.zip(type.types).map { |arg, elem| value(arg, elem) }
          return IR::Return.new(IR::Compose.new(type, values, node), node)
        end
        raise error(node, "#{@method.name} returns a value") unless args.size == 1

        IR::Return.new(value(args[0], @method.return_type), node)
      end

      def call_statement(node)
        return [raise_statement(node)] if node.name == :raise && node.receiver.nil?
        return [sort_in_place(node)] if node.name == :sort_by! && node.receiver

        if node.name == :fill && node.receiver && !node.block && node.arguments&.arguments&.one?
          receiver = expression(node.receiver)
          if receiver.type.is_a?(Types::Array)
            writes = []
            array = capture_assignment(writes, mutable(receiver, :fill, node), 'array', node)
            item = capture_assignment(writes, value(node.arguments.arguments.first, array.type.elem), 'item', node)
            index = declare_hidden(Types::USIZE, 'i')
            target = IR::ElementTarget.new(array, IR::LocalRef.new(index, node), node)
            count = IR::ArraySize.new(array, Types::USIZE, node)
            return writes << IR::Times.new(count, index, [IR::Assign.new(target, item, node)], node, nil)
          end
        end
        return [clear_statement(node)] if node.name == :clear && node.receiver
        return tuple_unique_checks(node) if node.name == :uniq! && node.block
        return [loop_statement(node)] if node.block

        if node.name == :[]= && node.receiver
          args = node.arguments.arguments
          return [tuple_store(node, *args)] if args.size == 3
          raise error(node, 'an index of the subset is one value') unless args.size == 2

          map = expression(node.receiver)
          host = host_call(map, node)
          return [IR::Perform.new(host, node)] if host

          if map.type.is_a?(Types::Lookup::Indexed) && map.type.handler_table?
            return [IR::IndexedWrite.new(map, value(args.first, Types::USIZE), value(args.last, map.type.elem), node)]
          end

          sparse = map.type.is_a?(Types::Array) && map.type.elem.is_a?(Types::Optional)
          return instance_index_write(map, args, node) if map.type.is_a?(Types::Instance) || sparse
          return [IR::MapPut.new(map, value(args[0], map.type.key), value(args[1], map.type.value), node)] if map.type.is_a?(Types::Map)

          target = index_target(node.receiver, args[0...1], node)
          return [IR::Assign.new(target, value(args[1], target.type), node)]
        end
        set_op = operation_of_set(node)
        return [set_op] if set_op

        if node.attribute_write? && node.receiver
          base = expression(node.receiver)
          host = host_call(base, node)
          return [IR::Perform.new(host, node)] if host

          if base.type.is_a?(Types::Instance)
            if base.type.klass.methods.key?(node.name)
              call = instance_call(base, node.name, node.arguments.arguments, node)
              return [IR::Perform.new(call, node)]
            end
            return [instance_field_write(base, node)]
          end
          raise error(node, "an attribute is written to a Struct, not #{base.type}") unless base.type.is_a?(Types::Record)
          raise error(node, "#{base.type} is a Data, whose fields are not written") if base.type.immutable?

          field = node.name.to_s.delete_suffix('=').to_sym
          raise error(node, "#{base.type} has no member #{field}") unless base.type.fields.include?(field)

          target = IR::MemberTarget.new(place(base, node), field, node)
          return [IR::Assign.new(target, value(node.arguments.arguments[0], target.type), node)]
        end
        if node.name == :<< && node.receiver
          array = expression(node.receiver)
          if array.type == Types::STRING
            args = node.arguments&.arguments || []
            raise error(node, '<< of a String of the subset adds one String') unless args.size == 1

            return [IR::Append.new(array, value(args[0], Types::STRING), node)]
          end
        end

        call = expression(node)
        return [IR::Push.new(call.array, call.value, node)] if call.is_a?(IR::PushValue)
        return [IR::Perform.new(call, node)] if call.is_a?(IR::ArrayMutation)
        return [call] if call.is_a?(IR::Rotate)
        return [IR::Drop.new(call.array, node)] if call.is_a?(IR::Pop)
        raise error(node, 'a value whose value is not used') unless call.is_a?(IR::Call) || call.is_a?(IR::CCall)

        [IR::Perform.new(call, node)]
      end

      def operation_of_set(node)
        return nil unless %i[<< add merge].include?(node.name) && node.receiver && !node.block

        set = expression(node.receiver)
        return nil unless set.type.is_a?(Types::Set)

        args = node.arguments&.arguments || []
        raise error(node, "#{node.name} of a set takes one value") unless args.size == 1
        return IR::SetMerge.new(set, value(args[0], Types::Array.new(set.type.elem)), node) if node.name == :merge

        IR::SetAdd.new(set, value(args[0], set.type.elem), node)
      end

      def sort_in_place(node)
        raise error(node, 'sort_by! takes no arguments') if node.arguments
        raise error(node, '&. is out of the subset') if node.safe_navigation?

        array = expression(node.receiver)
        raise error(node, "sort_by! of #{array.type}") unless array.type.is_a?(Types::Array)

        IR::SortInPlace.new(mutable(array, :sort_by!, node), sort_block(node, array.type.elem), node)
      end

      def clear_statement(node)
        raise error(node, 'clear takes no arguments') if node.arguments || node.block
        raise error(node, '&. is out of the subset') if node.safe_navigation?

        target = expression(node.receiver)
        host = host_call(target, node)
        return IR::Perform.new(host, node) if host

        # Parameters and public fields may share their storage with the caller.
        private_storage = case target
                          when IR::LocalRef then !@params.include?(target.local)
                          when IR::FieldRef then !target.field.reader && !target.field.writer
                          end
        if target.type.is_a?(Types::Array) && !private_storage
          return IR::Perform.new(builtin_call(Builtins.lookup(target.type, :clear, 0), target, [], node), node)
        end
        return IR::Perform.new(instance_call(target, :clear, [], node), node) if target.type.is_a?(Types::Instance)

        raise error(node, "clear of #{target.type}") unless [Types::Array, Types::Map, Types::Set].any? { target.type.is_a?(it) }
        unless target.is_a?(IR::LocalRef) || target.is_a?(IR::FieldRef)
          raise error(node, 'clear of an expression (the subset clears a local or an instance variable)')
        end

        IR::Clear.new(mutable(target, :clear, node), node)
      end

      def raise_statement(node)
        args = node.arguments&.arguments || []
        error_node = args[0]
        if error_node.is_a?(Prism::CallNode) && error_node.name == :new && @program.project.bindings.located_error &&
           constant_name(error_node.receiver) == @program.project.bindings.located_error
          values = error_node.arguments&.arguments || []
          raise error(node, "#{error_node.receiver.slice}.new takes the code, the offset and the length") unless values.size == 3

          return IR::RaisePattern.new(value(values[0], @program.c_api.error_type), value(values[1], Types::USIZE),
                                      value(values[2], Types::USIZE), node)
        end
        if error_node.is_a?(Prism::CallNode) && error_node.name == :from_code && error_node.receiver &&
           c_error_class?(error_node.receiver)
          values = error_node.arguments&.arguments || []
          raise error(node, "#{@program.project.bindings.error&.name}.from_code takes the code") unless values.size == 1

          return IR::RaiseCError.new(value(values[0], @program.c_api.error_type), node)
        end
        raise_exception_class(node, args) || IR::RaiseInternal.new(node)
      end
    end
  end
end
