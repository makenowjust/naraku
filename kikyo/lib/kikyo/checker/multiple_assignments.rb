# frozen_string_literal: true

module Kikyo
  class Checker
    module MultipleAssignments
      private

      def multi_write(node)
        raise error(node, 'a multiple assignment of the subset has no splat') if node.rest || !node.rights.empty?

        values = node.value
        unless values.is_a?(Prism::ArrayNode) && values.elements.size == node.lefts.size
          raise error(node, 'a multiple assignment of the subset assigns as many values as its targets')
        end

        swap = slice_swap(node, values.elements)
        return swap if swap

        targets = node.lefts.map do |left|
          case left
          when Prism::InstanceVariableTargetNode then IR::FieldTarget.new(field_of(left.name, left), left)
          when Prism::IndexTargetNode then index_target(left.receiver, left.arguments&.arguments || [], left)
          when Prism::LocalVariableTargetNode
            local = @scopes.fetch(-1 - left.depth)[left.name]
            IR::LocalTarget.new(local, left) if local
          else raise error(left, "a target of a multiple assignment out of the subset: #{left.type}")
          end
        end
        # Infer new locals only after reading all right-hand sides in the old scope.
        checked = values.elements.zip(targets).map { |v, t| t ? value(v, t.type) : expression(v) }
        targets.each_index do |i|
          next if targets[i]

          left = node.lefts[i]
          scope = @scopes.fetch(-1 - left.depth)
          type = checked[i].type
          raise error(left, "cannot infer the type of #{left.name} in multiple assignment") if type.is_a?(Types::Literal) || type == Types::VOID

          local = scope[left.name] || declare(left.name, type, scope)
          targets[i] = IR::LocalTarget.new(local, left)
          checked[i] = coerce(checked[i], local.type, values.elements[i])
        end
        targets.each { assigned(it.local, node) if it.is_a?(IR::LocalTarget) }
        IR::MultiAssign.new(targets, checked, node)
      end

      # Prism compares node structure while ignoring source locations.
      def same_syntax?(left, right) = left === right # rubocop:disable Style/CaseEquality

      def slice_read?(value, target)
        value.is_a?(Prism::CallNode) && value.name == :[] && !value.block && !value.safe_navigation? &&
          same_syntax?(target.receiver, value.receiver) && same_syntax?(target.arguments, value.arguments)
      end

      # A disjoint swap of equal slices needs no temporary array.
      def slice_swap(node, values)
        return unless node.lefts.size == 2 && node.lefts.all?(Prism::IndexTargetNode)

        first, second = node.lefts
        return unless first.receiver.is_a?(Prism::InstanceVariableReadNode)
        return unless same_syntax?(first.receiver, second.receiver)
        return unless values.zip([second, first]).all? { |value, target| slice_read?(value, target) }

        args = node.lefts.map { it.arguments&.arguments }
        return unless args.all? { it&.size == 2 && it.all?(Prism::IntegerNode) }

        (a, len), (b, other) = args.map { it.map(&:value) }
        return unless len == other && (a - b).abs >= len && [a, b, len].all? { it.between?(0, 0xffff_ffff) }

        array = mutable(expression(first.receiver), :[]=, node)
        return unless array.type.is_a?(Types::Array)

        IR::SwapSlices.new(array, a, b, len, node)
      end

      # An out-of-range subscript would supply nil where a source array is required.
      def required_array(ir)
        ir.is_a?(IR::Element) && %i[index sparse].include?(ir.which) ? ir.with(which: :required) : ir
      end

      def tuple_store(node, offset, length, rhs)
        array = mutable(expression(node.receiver), :[]=, node)
        index = value(offset, Types::USIZE)
        tuple = expression(rhs)
        if array.type.is_a?(Types::Array) && tuple.type.is_a?(Types::Array) && tuple.type.elem.is_a?(Types::Int)
          elem = array.type.elem
          if elem == tuple.type.elem || (elem.is_a?(Types::Optional) && elem.widened? && elem.inner == tuple.type.elem)
            return IR::SliceStore.new(array, index, value(length, Types::USIZE), required_array(tuple), node)
          end
        end
        unless array.type.is_a?(Types::Array) && array.type.elem.is_a?(Types::Int) &&
               length.is_a?(Prism::IntegerNode) && tuple.type.is_a?(Types::Tuple) &&
               length.value == tuple.type.types.size && tuple.type.types.all? { it == array.type.elem }
          raise error(node, 'slice assignment requires an integer array, a literal length and a matching tuple')
        end

        IR::TupleStore.new(array, index, tuple, node)
      end

      def tuple_write(node)
        first_fields = node.rest.is_a?(Prism::ImplicitRestNode)
        raise error(node, 'a multiple assignment of the subset has no splat') if (node.rest && !first_fields) || !node.rights.empty?

        # Ruby evaluates setter receivers before the RHS and calls them
        # after destructuring, in left-to-right assignment order.
        stmts = []
        receivers = {}
        node.lefts.grep(Prism::CallTargetNode).each do |left|
          receiver = expression(left.receiver)
          raise error(left, 'a tuple setter needs an instance receiver') unless receiver.type.is_a?(Types::Instance)

          local = declare_hidden(receiver.type)
          stmts << IR::Assign.new(IR::LocalTarget.new(local, left), receiver, left)
          receivers[left] = IR::LocalRef.new(local, left)
        end
        value = expression(node.value)
        type = value.type
        range_by_first_and_last(type, node)
        reference = type.is_a?(Types::Instance) && type.klass.kind == :reference_tuple
        fields = type.fields if type.is_a?(Types::Tuple)
        fields = type.klass.indexed_fields if reference
        unless fields && (first_fields ? fields.size > node.lefts.size : fields.size == node.lefts.size)
          raise error(node, 'a multiple assignment of the subset assigns an array literal of as many values as its ' \
                            "targets, or a tuple of as many fields (not #{type})")
        end

        tuple = declare_hidden(type)
        stmts << IR::Assign.new(IR::LocalTarget.new(tuple, node), value, node)
        members = node.lefts.zip(fields).map do |left, field|
          base = IR::LocalRef.new(tuple, left)
          next IR::Member.new(base, field, left) unless reference

          # A setter on the left may change a later field of the same object.
          capture_assignment(stmts, IR::InstanceField.new(base, type.klass.fields.fetch(field), left), 'item', left)
        end
        node.lefts.zip(members) do |left, member|
          case left
          when Prism::LocalVariableTargetNode
            next if left.name.start_with?('_')

            stmts << IR::Assign.new(*field_to_local(member, left), left)
          when Prism::CallTargetNode
            call = instance_call(receivers.fetch(left), left.name, [member], left) { |type| coerce_tuple_member(member, type, left) }
            stmts << IR::Perform.new(call, left)
          when Prism::InstanceVariableTargetNode then stmts << IR::Assign.new(*field_to_instance_variable(member, left), left)
          else raise error(left, "a target of a multiple assignment of a tuple is a local or an instance variable, not #{left.type}")
          end
        end
        stmts
      end

      def field_to_instance_variable(member, left)
        field = field_of(left.name, left)
        [IR::FieldTarget.new(field, left), coerce_tuple_member(member, field.type, left)]
      end

      def coerce_tuple_member(member, type, left)
        converted = coerce(member, type, left)
        raise error(left, "#{left.name} is not of #{member.type} (a field of a tuple)") if converted.is_a?(IR::Convert) && converted.check

        converted
      end

      def field_to_local(member, left)
        scope = @scopes[-1 - left.depth]
        if (local = scope[left.name])
          converted = coerce_tuple_member(member, local.type, left)
          assigned(local, left)
        else
          converted = member
          local = declare(left.name, member.type, scope)
        end
        [IR::LocalTarget.new(local, left), converted]
      end

      def declare_hidden(type, base = type.name.to_s.split('::').last)
        name = base
        count = 1
        name = "#{base}_#{count += 1}" while hidden_name_taken?(name)
        local = IR::Local.new(name.to_sym, type, @project.local_name(name))
        @locals << local
        local
      end

      def hidden_name_taken?(name) = @local_names.include?(name.to_sym) || @locals.any? { it.c_name == name }
    end
  end
end
