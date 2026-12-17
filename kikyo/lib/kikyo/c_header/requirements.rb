# frozen_string_literal: true

require_relative '../ir'
require_relative '../types'

module Kikyo
  class CHeader
    # Collect runtime operations in one pass. Keep first-use order for helpers
    # whose definitions are emitted in the order they occur in the program.
    class Requirements
      # The new arrays that `freeze` copies into one object after they are made.
      FROZEN_COPIES = [IR::Uniq, IR::Flatten, IR::CArrayField].freeze

      attr_reader :operations, :local_types, :min_max, :bit_lengths, :flattened, :uniq_arrays, :included_arrays,
                  :compared_arrays, :writable_tables, :new_identity_maps, :cached_maps, :cleared

      def initialize(functions, escapes)
        @operations = Hash.new { |h, type| h[type] = Set.new }
        @local_types = Set.new
        @min_max = Set.new
        @bit_lengths = Set.new
        @flattened = Set.new
        @uniq_arrays = Set.new
        @included_arrays = Set.new
        @compared_arrays = Set.new
        @writable_tables = Set.new
        @new_identity_maps = Set.new
        @cached_maps = Set.new
        @cleared = Set.new
        @needs_abort = false
        functions.each { collect_function(it, escapes) }
      end

      def needs_abort? = @needs_abort

      private

      def collect_function(function, escapes)
        function.locals.each { @local_types << it.type }
        # Emit API result types after literal types, as in the original header.
        api_types = []
        frozen = {}.compare_by_identity
        IR.walk(function.body) do |ir|
          case ir
          when IR::ArrayLiteral, IR::Compose then @local_types << ir.type
          when IR::CCall then api_types.concat(ir.results)
          when IR::CArrayField then api_types << ir.type
          end
          collect_tables(ir)
          collect_sized_array(ir, frozen)
          next if frozen[ir] && FROZEN_COPIES.none? { ir.is_a?(it) }

          collect_arrays(ir, escapes, function)
        end
        @local_types.merge(api_types)
      end

      def collect_tables(ir)
        case ir
        when IR::Clear then collect_clear(ir.target.type)
        when IR::Compare
          @compared_arrays << ir.left.type if ir.op != :equal? && ir.left.type.is_a?(Types::Array)
        when IR::Uniq then @uniq_arrays << Types.storage(ir.type)
        when IR::IndexedWrite then @writable_tables << ir.array.type
        when IR::Lookup
          @needs_abort = true
          @operations[ir.array.type] << :lookup if ir.array.type.is_a?(Types::Map)
        when IR::ArrayCache then @needs_abort = true
        when IR::MapFetch then @operations[ir.array.type] << :fetch
        when IR::MapHas then @operations[ir.map.type] << :has_key
        when IR::NewMap then @new_identity_maps << ir.type if ir.type.is_a?(Types::Lookup::Identity)
        when IR::MapCache then @cached_maps << ir.map.type
        end
      end

      def collect_clear(type)
        type = type.inner if type.is_a?(Types::Optional)
        case type
        when Types::Tuple, Types::Record then type.types.each { collect_clear(it) }
        when Types::Array, Types::Str, Types::Map, Types::Set
          type = Types.storage(type)
          return unless @cleared.add?(type)

          if type.is_a?(Types::Map)
            collect_clear(type.key)
            collect_clear(type.value)
          else
            collect_clear(type.elem)
          end
        end
      end

      def collect_arrays(ir, escapes, function)
        case ir
        when IR::NewArray then @operations[Types.storage(ir.type)] << :capacity if ir.capacity
        when IR::DupArray, IR::SortedCopy then @operations[Types.storage(ir.type)] << :dup
        when IR::FilledArray then @operations[Types.storage(ir.type)] << :new_filled
        when IR::ArrayLiteral then @operations[Types.storage(ir.type)] << :reserve
        when IR::Rotate then @operations[Types.storage(ir.array.type)] << :rotate
        when IR::Push
          ops = @operations[Types.storage(ir.array.type)]
          ops << :room if IR.push_in_place?(ir)
          ops << :room_for if IR.push_chain(ir)
        when IR::ArrayMutation then @operations[Types.storage(ir.array.type)] << ir.operation
        when IR::Element
          @operations[Types.storage(ir.array.type)] << :get if ir.which == :index && ir.array.type.elem.is_a?(Types::Optional)
        when IR::Append then @operations[Types.storage(ir.string.type)] << :append
        when IR::Contains
          type = Types.storage(ir.array.type)
          # Non-scalar elements need their equality function first.
          Types.scalar?(type.elem) ? @operations[type] << :include : @included_arrays << type
        when IR::MinMax then @min_max << [ir.op, ir.type]
        when IR::BitLength then @bit_lengths << ir.type
        when IR::Concat then @operations[Types.storage(ir.type)] << :concat
        when IR::Slice then @operations[Types.storage(ir.type)] << ir.operation
        when IR::SortKey then ir.values.select { Types.reference?(it.type) }.each { @operations[Types.storage(it.type)] << :compare }
        when IR::ArrayMax then @operations[Types.storage(ir.array.type)] << :max
        when IR::Flatten then @flattened << Types.storage(ir.array.type)
        when IR::CCall then collect_c_call(ir)
        when IR::CArrayField then collect_array_field(ir, escapes.fetch(function.decl))
        end
      end

      # The functions that each of `ir` and the expressions in it uses.
      def collect_sized_array(ir, frozen)
        case ir
        when IR::Freeze
          frozen[ir.array] = true
          name =
            case ir.array
            when IR::NewArray then nil
            when IR::ArrayLiteral, IR::MapArray, IR::BlockArray then :new_frozen
            when IR::Slice then :frozen_slice
            when IR::Concat then :frozen_concat
            when IR::FilledArray then :frozen_new_filled
            else :frozen_dup
            end
          @operations[Types.storage(ir.type)] << name if name
        when IR::MapArray, IR::BlockArray then @operations[Types.storage(ir.type)] << :sized unless frozen[ir]
        end
      end

      def collect_array_field(ir, escapes)
        return @operations[Types.storage(ir.type)] << :from unless ir.view?

        @operations[Types.storage(ir.type)] << :view if escapes.kept?(ir)
      end

      def collect_c_call(ir)
        @operations[Types.storage(Types::STRING)] << :at if ir.args.any?(IR::ByteView)
        ir.function.outputs.each do |output|
          type = Types.storage(output.type)
          case output.kind
          when :capped then @operations[type] << :capacity
          when :fixed then @operations[type] << :from
          when :view, :list then @operations[type] << :view
          when :strings
            @operations[type] << :of_strings
            @operations[type.elem] << :from
          end
        end
      end
    end
  end
end
