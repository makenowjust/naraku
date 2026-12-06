# frozen_string_literal: true

require_relative 'c_code'
require_relative 'ir'
require_relative 'types'

module Kikyo
  # The multiple assignments for `Checker`: `a, b = b, a` (an array literal of
  # as many values as the targets), and `a, b = tuple` (the fields of a tuple
  # in a local that the Ruby does not name).
  module MultipleAssignments
    private

    def multi_write(node)
      raise error(node, 'a multiple assignment of the subset has no splat') if node.rest || !node.rights.empty?

      values = node.value
      unless values.is_a?(Prism::ArrayNode) && values.elements.size == node.lefts.size
        raise error(node, 'a multiple assignment of the subset assigns as many values as its targets')
      end

      targets = node.lefts.map do |left|
        case left
        when Prism::IndexTargetNode then index_target(left.receiver, left.arguments&.arguments || [], left)
        when Prism::LocalVariableTargetNode then IR::LocalTarget.new(lookup_local(left.name, left.depth, left), left)
        else raise error(left, "a target of a multiple assignment out of the subset: #{left.type}")
        end
      end
      checked = values.elements.zip(targets).map { |v, t| value(v, t.type) }
      targets.each { assigned(it.local, node) if it.is_a?(IR::LocalTarget) }
      IR::MultiAssign.new(targets, checked, node)
    end

    # `a, b = tuple`: the tuple in a hidden local, and each of its fields
    # assigned to a local, new or of the type of the field (a local whose name
    # begins with `_` takes none), or to an instance variable (`@a, @b =
    # tuple`). `a, b, = tuple` assigns its first fields.
    def tuple_write(node)
      first_fields = node.rest.is_a?(Prism::ImplicitRestNode)
      raise error(node, 'a multiple assignment of the subset has no splat') if (node.rest && !first_fields) || !node.rights.empty?

      value = expression(node.value)
      type = value.type
      range_by_first_and_last(type, node)
      unless type.is_a?(Types::Tuple) && (first_fields ? type.fields.size > node.lefts.size : type.fields.size == node.lefts.size)
        raise error(node, 'a multiple assignment of the subset assigns an array literal of as many values as its ' \
                          "targets, or a tuple of as many fields (not #{type})")
      end

      tuple = declare_hidden(type)
      stmts = [IR::Assign.new(IR::LocalTarget.new(tuple, node), value, node)]
      node.lefts.zip(type.fields) do |left, field|
        member = IR::Member.new(IR::LocalRef.new(tuple, left), field, left)
        case left
        when Prism::LocalVariableTargetNode
          next if left.name.start_with?('_')

          stmts << IR::Assign.new(*field_to_local(member, left), left)
        when Prism::InstanceVariableTargetNode then stmts << IR::Assign.new(*field_to_instance_variable(member, left), left)
        else raise error(left, "a target of a multiple assignment of a tuple is a local or an instance variable, not #{left.type}")
        end
      end
      stmts
    end

    # The target and the value of the assignment of a field of a tuple to the
    # instance variable `left`, of the type of the field.
    def field_to_instance_variable(member, left)
      field = field_of(left.name, left)
      converted = coerce(member, field.type, left)
      raise error(left, "#{left.name} is not of #{member.type} (a field of a tuple)") if converted.is_a?(IR::Convert) && converted.check

      [IR::FieldTarget.new(field, left), converted]
    end

    # The target and the value of the assignment of a field of a tuple to the
    # local `left`.
    def field_to_local(member, left)
      scope = @scopes[-1 - left.depth]
      if (local = scope[left.name])
        converted = coerce(member, local.type, left)
        raise error(left, "#{left.name} is not of #{member.type} (a field of a tuple)") if converted.is_a?(IR::Convert) && converted.check

        assigned(local, left)
      else
        converted = member
        local = declare(left.name, member.type, scope)
      end
      [IR::LocalTarget.new(local, left), converted]
    end

    # A local of a value that the Ruby does not name, named after its type, as
    # no local of the method is.
    def declare_hidden(type)
      base = type.name.to_s.split('::').last
      name = base
      count = 1
      name = "#{base}_#{count += 1}" while hidden_name_taken?(name)
      local = IR::Local.new(name.to_sym, type, CCode.local_name(name))
      @locals << local
      local
    end

    def hidden_name_taken?(name) = @local_names.include?(name.to_sym) || @locals.any? { it.c_name == name }
  end
end
