# frozen_string_literal: true

module Kikyo
  class CApi
    # Error returns are translated into exceptions in Ruby.
    # `slots` are the C arguments in order: `[:input, i, part]` or `[:output, j]` (`[:output, j, part]` of a view).
    Signature = Data.define(:name, :inputs, :outputs, :returned, :slots, :host) do
      def results = [*(returned.result? ? [returned.type] : []), *outputs.map(&:type)]

      def fallible? = error? || outputs.any?(&:allocates?)

      # A host operation can run Ruby. Evaluate it once in source order,
      # including when a debug assertion reuses the return value.
      def statements? = host || error? || !outputs.empty?

      def error? = returned.kind == :error

      def to_s = name
    end

    class Signature
      # `kind`: `:value`, `:pointer`, `:bytes`, `:array` or `:cap` (the capacity of an output).
      Input = Data.define(:kind, :type, :object, :params)

      # `kind`: `:capped`, `:fixed`, `:view` (not copied), `:value`, `:list` (of `mapping.bindings.lists`) or `:strings`.
      Output = Data.define(:kind, :param, :type, :elem, :cap, :fixed) do
        def allocates? = %i[capped fixed view list strings].include?(kind)
      end

      # `kind`: `:value`, `:struct`, `:object` (`T?`, as it may be `NULL`), `:count`, `:error` or `:void`.
      Returned = Data.define(:kind, :type, :c) do
        def result? = %i[value struct object].include?(kind)
      end

      def self.of(function, mapping, host: false)
        name = function.name
        params = function.params
        inputs = []
        outputs = []
        slots = []
        fixed_param, fixed_macro = mapping.headers.annotations(name)['fixed'] || mapping.bindings.fixed_outputs[name]
        i = 0
        while i < params.size
          param = params[i]
          type = param.type
          after = params[i + 1]
          where = "the parameter #{param.name} of #{name} (#{type})"
          if param.name.to_s.start_with?('out_')
            if view_of?(type, after)
              elem = mapping.value_type(type.target.target)
              outputs << Output.new(kind: :view, param:, type: Types::Array.new(elem), elem:, cap: nil, fixed: nil)
              slots << [:output, outputs.size - 1, 0] << [:output, outputs.size - 1, 1]
              i += 2
              next
            end
            raise Unsupported, "#{where} is an output, a pointer" unless type.pointers == 1 && !type.const

            target = type.target
            if param.name == fixed_param
              elem = mapping.value_type(target)
              array = elem == Types::INTS.fetch(:u8) ? Types::STRING : Types::Array.new(elem)
              outputs << Output.new(kind: :fixed, param:, type: array, elem:, cap: nil, fixed: fixed_macro)
            elsif after&.name == 'cap' && after.type.name == 'size_t' && !after.type.pointer?
              elem = mapping.value_type(target)
              raise Unsupported, "#{where} has a capacity: it is of integers or structs" if elem.is_a?(Types::FixedArray)

              array = elem == Types::INTS.fetch(:u8) ? Types::STRING : Types::Array.new(elem)
              inputs << Input.new(kind: :cap, type: Types::USIZE, object: nil, params: [after])
              outputs << Output.new(kind: :capped, param:, type: array, elem:, cap: inputs.size - 1, fixed: nil)
              slots << [:output, outputs.size - 1] << [:input, inputs.size - 1, 0]
              i += 2
              next
            else
              outputs << output_value(target, param, mapping, where)
            end
            slots << [:output, outputs.size - 1]
          else
            input, count = input_of(params, i, mapping, where)
            if input.type.is_a?(Types::Opaque) && mapping.headers.annotations(name)['nullable'] == [param.name]
              input = input.with(type: Types::Optional.new(input.type))
            end
            inputs << input
            count.times { slots << [:input, inputs.size - 1, it] }
            i += count
            next
          end
          i += 1
        end
        raise Unsupported, "#{name} has no fixed output named #{fixed_param}" if fixed_param && outputs.none? { it.kind == :fixed }

        returned = returned_of(function, mapping, fixed_param)
        check_written(returned, name) if outputs.any? { it.kind == :capped }
        new(name:, inputs:, outputs:, returned:, slots:, host:)
      end

      def self.view_of?(type, after)
        type.pointers == 2 && type.const && after&.name.to_s.start_with?('out_') && after.type.name == 'size_t' &&
          after.type.pointers == 1 && !after.type.const
      end

      def self.check_written(returned, name)
        return if returned.kind == :value && returned.type.is_a?(Types::Record) && returned.type.fields.include?(:written)

        raise Unsupported, "#{name} has an output with a capacity, but returns no written"
      end

      def self.output_value(target, param, mapping, where)
        if target.name && (mapping.bindings.lists.key?(target.name) || target.name == mapping.bindings.strings)
          return Output.new(kind: target.name == mapping.bindings.strings ? :strings : :list, param:,
                            type: mapping.named_type(target.name), elem: nil, cap: nil, fixed: nil)
        end
        type = mapping.value_type(target)
        raise Unsupported, "#{where} is out of the outputs of the C API" if type.is_a?(Types::FixedArray)

        Output.new(kind: :value, param:, type:, elem: nil, cap: nil, fixed: nil)
      end

      def self.input_of(params, i, mapping, where)
        type = params[i].type
        after = params[i + 1]
        return [Input.new(kind: :value, type: mapping.value_type(type), object: nil, params: [params[i]]), 1] unless type.pointer?
        raise Unsupported, "#{where} is out of the parameters of the C API" unless type.pointers == 1

        target = type.target
        if type.const && after && after.type.name == 'size_t' && !after.type.pointer?
          elem = mapping.value_type(target)
          kind, array = type.name == 'uint8_t' ? [:bytes, Types::STRING] : [:array, Types::Array.new(elem)]
          return [Input.new(kind:, type: array, object: nil, params: params[i, 2]), 2]
        end

        struct = mapping.headers.struct(type.name)
        raise Unsupported, "#{where} is out of the parameters of the C API" unless struct

        object = mapping.object(type.name)
        if struct.complete? && type.const
          [Input.new(kind: :pointer, type: mapping.named_type(type.name), object:, params: [params[i]]), 1]
        else
          [Input.new(kind: :value, type: object, object:, params: [params[i]]), 1]
        end
      end

      def self.returned_of(function, mapping, fixed_param)
        type = function.return_type
        return Returned.new(kind: :void, type: Types::VOID, c: 'void') if type.name == 'void' && !type.pointer?

        if fixed_param
          raise Unsupported, "#{function.name} returns the number of its fixed output, a size_t" unless type.name == 'size_t'

          return Returned.new(kind: :count, type: Types::USIZE, c: 'size_t')
        end
        if mapping.bindings.error && type.name == mapping.bindings.error.c && !type.pointer?
          return Returned.new(kind: :error, type: mapping.error_type,
                              c: type.name)
        end
        return Returned.new(kind: :value, type: mapping.value_type(type), c: type.text.strip) unless type.pointer?

        struct = type.pointers == 1 && mapping.headers.struct(type.name)
        raise Unsupported, "#{function.name} returns #{type}, out of the returns of the C API" unless struct

        if struct.complete? && type.const
          Returned.new(kind: :struct, type: mapping.named_type(type.name), c: type.text.strip)
        else
          Returned.new(kind: :object, type: Types::Optional.new(mapping.object(type.name)), c: type.text.strip)
        end
      end
    end
  end
end
