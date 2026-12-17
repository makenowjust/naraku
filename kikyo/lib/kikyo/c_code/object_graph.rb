# frozen_string_literal: true

require_relative '../c_code'
require_relative 'index_bits'

module Kikyo
  module CCode
    # Emit storage and reset statements for a caller-owned C struct named *state.
    # Register addresses before descending into children to preserve cycles.
    class ObjectGraph
      include TypeNames

      attr_reader :fields, :definitions, :setup

      def initialize(program)
        @project = program.project
        @references = {}.compare_by_identity
        @fields = []
        @definitions = []
        @setup = []
        program.tables.each do |table|
          value = Object.const_get(table.namespace.name).const_get(table.name)
          bind_table(value, table.type, table.c)
        end
      end

      def bind(value, type, address)
        raise ArgumentError, 'object already bound' if @references.key?(value)

        @references[value] = [type, address]
        address
      end

      def store(value, type)
        if type.is_a?(Types::Optional) && (type.pointer? || type.inner.is_a?(Types::Int))
          return c_nil(type) if value.nil?

          return "(#{c_type(type)}){.present = true, .value = #{scalar(value, type.inner)}}" if type.boxed?

          type = type.inner
        end
        return bound_method(value, type) if type.is_a?(Types::Union) && type.methods?
        return scalar(value, type) unless Types.reference?(type)

        if (existing = @references[value])
          raise ArgumentError, "shared object has types #{existing.first} and #{type}" unless existing.first == type

          return existing.last
        end
        name = "object_#{fields.size}"
        fields << "#{c_type(type)} #{name};"
        address = bind(value, type, "&state->#{name}")
        init = initializer(value, type)
        setup << "state->#{name} = (#{c_type(type)}){#{init}};"
        address
      end

      private

      def bind_table(value, type, address)
        return unless type.is_a?(Types::Array) && value.is_a?(Array)
        return if @references.key?(value)

        bind(value, type, address)
        return unless type.elem.is_a?(Types::Array)

        value.each_with_index { |row, i| bind_table(row, type.elem, "#{address}->items[#{i}]") }
      end

      def scalar(value, type)
        return value.to_s if type == Types::BOOL && [true, false].include?(value)

        if type.is_a?(Types::Int) && value.is_a?(Integer) && type.range.cover?(value)
          return 'INT64_MIN' if value == -(1 << 63)

          return value >= (1 << 63) ? "#{value}ULL" : value.to_s
        end
        raise ArgumentError, "invalid initializer for #{type}: #{value.inspect}"
      end

      def initializer(value, type)
        case type
        when Types::Array
          raise ArgumentError, "expected an array for #{type}" unless value.is_a?(Array)

          "#{items(value, type.elem)}, #{value.size}, #{value.size}"
        when Types::CompareByIdentity then identity_hash(value, type)
        when Types::Instance
          fields = type.klass.fields.values
          unless type.klass.kind == :reference_tuple && value.is_a?(Array) && value.size == fields.size
            raise ArgumentError, "expected a reference tuple for #{type}"
          end

          fields.zip(value).map { |field, item| store(item, field.type) }.join(', ')
        else raise ArgumentError, "unsupported graph type #{type}"
        end
      end

      def bound_method(value, type)
        key = value.is_a?(Project::ArrayBinding) ? value.target : Types::MethodTarget.key(value)
        variant = type.variants.find { it.key == key } or raise ArgumentError, "unknown method target #{key}"
        receiver = if variant.is_a?(Types::ArrayTarget)
                     if variant.offset.positive? && !@references.key?(value.receiver)
                       raise ArgumentError, 'bind the compact array storage before serializing an offset reader'
                     end

                     store(value.receiver, variant.array)
                   elsif variant.singleton
                     'NULL'
                   else
                     store(value.receiver, Types::Instance.new(variant.klass))
                   end
        tag = type.tag.constant(type.symbol_of(variant))
        "(#{type.c}){#{tag}, {.#{type.member_of(variant)} = #{receiver}}}"
      end

      def identity_hash(value, type)
        raise ArgumentError, 'expected a compare_by_identity hash' unless value.is_a?(Hash) && value.compare_by_identity?

        "#{items(value.keys, type.key)}, #{items(value.values, type.elem)}, #{value.size}, #{value.size}"
      end

      # Give each distinct tuple a stable address even when the initial
      # values are equal. Already shared or externally bound rows keep
      # their original addresses through the ordinary store path.
      def tuple_items(rows, type, name)
        return unless type.is_a?(Types::Instance) && type.klass.kind == :reference_tuple

        columns = type.klass.fields.values
        return unless rows.all? { it.is_a?(Array) && it.size == columns.size && !@references.key?(it) }
        return unless rows.uniq(&:object_id).size == rows.size

        expressions = columns.zip(rows.transpose).map do |field, values|
          if field.type.is_a?(Types::Int)
            values.each { scalar(it, field.type) }
            IndexBits.expression(values)
          elsif @references.key?(values.first) && values.all? { it.equal?(values.first) }
            store(values.first, field.type)
          end
        end
        return unless expressions.all?

        storage = "#{name}_rows"
        fields << "#{c_type(type)} #{storage}[#{rows.size}];"
        rows.each_with_index { |row, i| bind(row, type, "&state->#{storage}[#{i}]") }
        setup << "for (size_t i = 0; i < #{rows.size}; i++) { " \
                 "state->#{storage}[i] = (#{c_type(type)}){#{expressions.join(', ')}}; " \
                 "state->#{name}[i] = &state->#{storage}[i]; }"
      end

      def items(values, type)
        return 'NULL' if values.empty?

        name = "elements_#{fields.size}"
        fields << "#{c_value(type)} #{name}[#{values.size}];"
        return "state->#{name}" if values.size >= 64 && tuple_items(values, type, name)

        if type.is_a?(Types::Int) || type == Types::BOOL
          literals = values.map { scalar(it, type) }
          if values.size >= 64 && (expression = IndexBits.expression(values))
            setup << "for (size_t i = 0; i < #{values.size}; i++) state->#{name}[i] = #{expression};"
          else
            definitions << "static const #{c_value(type)} initial_#{name}[] = {#{literals.join(',')}};"
            setup << "memcpy(state->#{name}, initial_#{name}, sizeof(state->#{name}));"
          end
        else
          values.each_with_index { |v, i| setup << "state->#{name}[#{i}] = #{store(v, type)};" }
        end
        "state->#{name}"
      end
    end
  end
end
