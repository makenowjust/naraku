# frozen_string_literal: true

require_relative '../types'

module Kikyo
  class CApi
    class Mapping
      INTS = Types::INTS.values.to_h { [it.c, it] }.freeze

      RANGE = Types::Tuple.new(name: 'Naraku::C::range', c: 'nk_range_t', stem: 'ink_range', fields: %i[first last],
                               types: [Types::INTS.fetch(:u32)] * 2, doc: [])

      STRINGS = Types::Array.new(Types::Array.new(Types::INTS.fetch(:u32)))

      # The structs of the items in a field and their number in `len`, read in place as a view is.
      LISTS = { 'nk_ranges_t' => 'ranges', 'nk_fold_classes_t' => 'elements' }.freeze

      # Fixed outputs without a capacity; the returned `size_t` is the number written, not a result.
      FIXED_OUTPUTS = {
        'nk_encoding_fold' => %w[out_codes NK_MAX_FOLD_LEN],
        'nk_encoding_unfold' => %w[out_codes NK_MAX_UNFOLD_LEN],
        'nk_encoding_unfold_prefixes' => %w[out_prefixes NK_MAX_UNFOLD_PREFIXES],
        'ink_peek_table' => %w[out_table INK_PEEK_TABLE_LEN],
      }.freeze

      ARRAY_FIELD_LENGTHS = { 'nk_char_name_t' => %w[codes codes_len] }.freeze

      attr_reader :headers
      # The enum of the translated files of `%a{kikyo:c_enum: c}`, or nil.
      attr_writer :c_enum

      # `referenced`: the macros that the translated files use, evaluated at once.
      def initialize(headers, modules, referenced: [])
        @headers = headers
        @modules = modules.to_h { [it.prefix, it.name] }
        @referenced = referenced
        @types = {}
        @functions = {}
        @objects = {}
      end

      def constant(c)
        if (found = @headers.enumerator(c))
          enum, value = found
          type = enum ? enum_set_type(enum) || named_type(enum.name) : Types.int_for(value..value)
          return Constant.new(name: c, type:, value:, c:)
        end
        return nil unless @headers.macro?(c)

        value = @headers.macro_values([*@referenced.select { @headers.macro?(it) }, c])[c]
        raise Unsupported, "#{c} is not a macro of an integer" unless value.is_a?(Integer)

        type = Types.int_for(value..value) or raise Unsupported, "#{c} is #{value}, out of the integers of Kikyo"
        Constant.new(name: c, type:, value:, c:)
      end

      def named_type(c)
        @types.fetch(c) do
          @types[c] = nil
          @types[c] = resolve_named(c)
        end
      end

      def error_type = named_type('nk_error_t')

      def object(c)
        return nil unless @headers.struct(c)

        @objects[c] ||= begin
          pointers = @headers.functions.each_value.flat_map(&:params).map(&:type).select { it.name == c && it.pointer? }
          const = !pointers.empty? && pointers.all?(&:const)
          prefix = prefix_of(c)
          class_name = c.delete_prefix("#{prefix}_").delete_suffix('_t').split('_').map(&:capitalize).join
          Types::Opaque.new(name: "#{@modules.fetch(prefix)}::#{class_name}", c: "#{'const ' if const}#{c}*", stem: stem(c))
        end
      end

      def function(c)
        return @functions[c] if @functions.key?(c)

        found = @headers.function(c)
        @functions[c] = found && Signature.of(found, self)
      end

      def value_type(type)
        unsupported = -> { raise Unsupported, "#{type} is out of the types of C that Kikyo translates" }
        unsupported.call if type.name.nil? || type.pointer?
        if type.array?
          elem = value_type(type.target)
          unsupported.call unless elem.is_a?(Types::Int) || elem == Types::BOOL || elem.is_a?(Types::Record)
          return Types::FixedArray.new(elem, type.length)
        end
        return Types::BOOL if %w[_Bool bool].include?(type.name)
        return INTS.fetch(type.name) if INTS.key?(type.name)

        found = named_type(type.name)
        unsupported.call unless [Types::Int, Types::Record, Types::Bits, Types::Enum].any? { found.is_a?(it) } || found == Types::BOOL
        found
      end

      # The translated methods do not read the fields that Kikyo does not translate.
      def field_type(type)
        value_type(type)
      rescue Unsupported
        Types::Unsupported.new(type.text)
      end

      # `const T* f` and `size_t f_len` after it are the items of an array and their number.
      def struct_field_type(fields, i)
        field = fields[i]
        type = field.type
        after = fields[i + 1]
        if type.pointers == 1 && type.const && after&.name == "#{field.name}_len" && after.type.name == 'size_t' &&
           !after.type.pointer?
          elem = value_type(type.target)
          return Types::PointerArray.new(elem, after.name.to_sym) if elem.is_a?(Types::Int) || elem.is_a?(Types::Record)
        end
        field_type(type)
      end

      def stem(c) = "ink_#{c.delete_prefix("#{prefix_of(c)}_").delete_suffix('_t')}"

      def kikyo_name(c)
        prefix = prefix_of(c)
        "#{@modules.fetch(prefix)}::#{c.delete_prefix("#{prefix}_")}"
      end

      def prefix_of(c) = @modules.keys.select { c.start_with?("#{it}_") }.max_by(&:size)

      private

      def resolve_named(c)
        case c
        when 'nk_range_t' then return RANGE
        when 'nk_ranges_t' then return Types::Array.new(RANGE)
        when 'nk_fold_classes_t' then return Types::Array.new(Types::INTS.fetch(:u32))
        when 'nk_strings_t' then return STRINGS
        end
        if (enum = @headers.enum(c))
          return @c_enum&.call(c) || enum_type(enum)
        end

        if (struct = @headers.struct(c))
          return nil unless struct.complete?

          record = Types::Record.new(name: kikyo_name(c), c:, stem: stem(c), fields: struct.fields.map { it.name.to_sym },
                                     types: [], docs: struct.fields.map { [] }, doc: [], extern: true, data: false)
          # The record is known before its fields, which may be of it.
          @types[c] = record
          struct.fields.each_index { record.types << struct_field_type(struct.fields, it) }
          return record
        end
        typedef = @headers.typedef(c) or return nil
        if (enum = enum_of_integer(c))
          return integer_of_enum(c, enum, typedef)
        end

        begin
          type = value_type(typedef)
        rescue Unsupported
          return nil
        end
        type
      end

      # `X_set_t` and `X_value_t` of an enum `X_t`.
      def enum_of_integer(c)
        base = c[/\A(\w+)_(?:set|value)_t\z/, 1] or return nil
        @headers.enum("#{base}_t")
      end

      def integer_of_enum(c, enum, typedef)
        raise Unsupported, "#{c} is not an integer of C" unless INTS.key?(typedef.name) && !typedef.pointer? && !typedef.array?

        int = INTS.fetch(typedef.name)
        enum_type = enum_type(enum)
        raise Unsupported, "#{c} does not hold the values of #{enum.name}" unless int.include?(enum_type.range)
        return enum_type if c.end_with?('_value_t')
        raise Unsupported, "#{c} is a set of #{enum.name}, whose values are not 1 bit each" if enum_type.enumerators

        Types::Bits.new(name: kikyo_name(c), c:, stem: stem(c), width: enum_type.max.bit_length, doc: [], int: true)
      end

      def enum_set_type(enum)
        set = "#{enum.name.delete_suffix('_t')}_set_t"
        @headers.typedef(set) ? named_type(set) : nil
      end

      def enum_type(enum)
        values = enum.enumerators.values
        flags = !values.empty? && values.uniq.size == values.size && values.all? { it.positive? && it.nobits?(it - 1) }
        min, max = flags ? [0, values.reduce(:|)] : values.minmax
        Types::Int.new(name: kikyo_name(enum.name).to_sym, c: enum.name, min: min || 0, max: max || 0, stem: stem(enum.name),
                       enumerators: flags ? nil : enum.enumerators)
      end
    end
  end
end
