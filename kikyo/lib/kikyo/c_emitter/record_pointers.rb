# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    # The locals of the Structs of the C API that are read through `const`
    # pointers in place of copies.
    module RecordPointers
      include CCode

      private

      # The locals of the Structs of the C API that only take items of arrays or
      # other such locals, which point to them, as they are read only, of the
      # structs whose arrays are not changed.
      def record_pointers(function)
        blocks = []
        targets = {}.compare_by_identity
        assigns = []
        pointers = {}.compare_by_identity
        IR.walk(function.body) do |ir|
          case ir
          when IR::Block then blocks << ir
          when IR::LocalTarget then targets[ir] = true
          when IR::Assign then assigns << ir if ir.target.is_a?(IR::LocalTarget)
          end
          ir.params.each { pointers[it] = true if it } if ir.respond_to?(:params)
          pointers[ir.local] = true if ir.is_a?(IR::LocalTarget)
        end
        excluded = {}.compare_by_identity
        blocks.each { |block| block.captures.each { excluded[it] = true } }
        params = function.params.zip(function.decl.pointer_params).to_h.compare_by_identity
        pointers.select! { |local, _| read_in_place?(local.type) && !params.key?(local) && !excluded[local] }
        assigns.each { targets.delete(it.target) }
        targets.each_key { pointers.delete(it.local) }
        loop do
          size = pointers.size
          assigns.each do |ir|
            local = ir.target.local
            next unless pointers[local]

            value = ir.value
            kept = value.is_a?(IR::Element) ||
                   (value.is_a?(IR::LocalRef) && !excluded[value.local] && (pointers[value.local] || params[value.local]))
            pointers.delete(local) unless kept
          end
          return pointers if pointers.size == size
        end
      end

      def read_in_place?(type) = type.is_a?(Types::Record) && type.extern && !@program.changed_records[c_type(type)]

      def pointer_assign(local, expr)
        pointer = expr.is_a?(Deref) ? expr.pointer : "&#{expr.flat}"
        declared = @declared[local]
        @declared[local] = true
        @out.line("#{"const #{c_type(local.type)}* " unless declared}#{local.c_name} = #{pointer};")
      end
    end
  end
end
