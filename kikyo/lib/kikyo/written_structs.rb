# frozen_string_literal: true

require_relative 'error'
require_relative 'ir'

module Kikyo
  # The locals of a method of `%a{kikyo:noarena}` whose fields are written.
  module WrittenStructs
    private

    # A local whose fields are written holds a Struct that no other object has, as in Ruby: it is set only to a
    # new Struct, and it is read only by its fields or returned.
    def written_structs(body)
      @written_structs.each { uses_of_written_struct(body, it) }
    end

    def uses_of_written_struct(ir, local)
      case ir
      when ::Array then ir.each { uses_of_written_struct(it, local) }
      when IR::Assign
        if ir.target.is_a?(IR::LocalTarget) && ir.target.local.equal?(local) && !ir.value.is_a?(IR::Compose)
          raise error(ir.node, "#{local.name}, whose fields are written, is set to other than a new #{local.type}")
        end
      when IR::MultiAssign
        if ir.targets.any? { it.is_a?(IR::LocalTarget) && it.local.equal?(local) }
          raise error(ir.node, "#{local.name}, whose fields are written, is set to other than a new #{local.type}")
        end
      when IR::LocalRef
        raise error(ir.node, "#{local.name}, whose fields are written, is read as a whole") if ir.local.equal?(local)

        return
      end
      return unless ir.is_a?(Data) && ir.class.name.start_with?('Kikyo::IR::')

      ir.to_h.each do |key, child|
        next if key == :base && child.is_a?(IR::LocalRef) && (ir.is_a?(IR::Member) || ir.is_a?(IR::MemberTarget))
        next if key == :value && child.is_a?(IR::LocalRef) && ir.is_a?(IR::Return)

        uses_of_written_struct(child, local)
      end
    end
  end
end
