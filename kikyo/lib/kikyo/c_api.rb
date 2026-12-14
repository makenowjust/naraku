# frozen_string_literal: true

require_relative 'headers'
require_relative 'types'

module Kikyo
  # A module of C (`%a{kikyo:c_header: PATH, c_prefix: PREFIX}`), looked up lazily in the headers.
  class CApi
    class Unsupported < StandardError; end

    class Table
      def initialize(&lookup)
        @lookup = lookup
        @values = {}
      end

      def [](key) = @values.fetch(key) { @values[key] = @lookup.call(key) }
      def key?(key) = !self[key].nil?
    end

    # An enumerator, of the type of its enum, or an integer macro, of the narrowest type of its value.
    Constant = Data.define(:name, :type, :value, :c)

    attr_reader :names, :parent, :prefix, :header, :constants, :aliases, :records

    attr_accessor :mapping

    def initialize(names, parent, prefix, header)
      @names = names
      @parent = parent
      @prefix = prefix
      @header = header
      @constants = Table.new { @mapping.constant("#{prefix.upcase}_#{it}") }
      @aliases = Table.new do |name|
        if name == :range then Mapping::RANGE
        elsif name.end_with?('_t') then @mapping.named_type("#{prefix}_#{name}")
        end
      end
      @records = Table.new { @mapping.object("#{prefix}_#{Kikyo.snake(it)}_t") }
    end

    def name = names.join('::')
    def kind = :module
    def class? = false
    def exception? = false
    def children = {}
    def methods = {}
    def fields = {}

    def nesting
      list = []
      ns = self
      while ns
        list << ns
        ns = ns.parent
      end
      list
    end

    def function(name) = @mapping.function("#{prefix}_#{name}")

    def object_struct(name)
      c = "#{prefix}_#{name}"
      record = @mapping.named_type(c) if @mapping.headers.struct(c)&.complete?
      record.is_a?(Types::Record) ? record : nil
    end

    class Mapping
      INTS = {
        'uint8_t' => :u8, 'uint16_t' => :u16, 'uint32_t' => :u32, 'uint64_t' => :u64, 'int32_t' => :i32,
        'int64_t' => :i64, 'size_t' => :usize
      }.freeze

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
        return Types::INTS.fetch(INTS[type.name]) if INTS.key?(type.name)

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
        when 'nk_pbuf_t' then return Types::STRING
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

        int = Types::INTS.fetch(INTS[typedef.name])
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

    # An error code but `NK_SUCCESS` raises `Naraku::C::Error` in Ruby; in C the call returns it.
    # `slots` are the C arguments in order: `[:input, i, part]` or `[:output, j]` (`[:output, j, part]` of a view).
    Signature = Data.define(:name, :inputs, :outputs, :returned, :slots) do
      def results = [*(returned.result? ? [returned.type] : []), *outputs.map(&:type)]

      def fallible? = error? || outputs.any?(&:allocates?)

      def statements? = error? || !outputs.empty?

      def error? = returned.kind == :error

      def to_s = name
    end

    # `kind`: `:value`, `:pointer`, `:bytes`, `:bytes_end`, `:array` or `:cap` (the capacity of an output).
    Input = Data.define(:kind, :type, :object, :params)

    # `kind`: `:capped`, `:fixed`, `:view` (not copied), `:value`, `:list` (of `Mapping::LISTS`) or `:strings`.
    Output = Data.define(:kind, :param, :type, :elem, :cap, :fixed) do
      def allocates? = %i[capped fixed view list strings].include?(kind)
    end

    # `kind`: `:value`, `:struct`, `:object` (`T?`, as it may be `NULL`), `:count`, `:error` or `:void`.
    Returned = Data.define(:kind, :type, :c) do
      def result? = %i[value struct object].include?(kind)
    end

    class Signature
      def self.of(function, mapping)
        name = function.name
        params = function.params
        inputs = []
        outputs = []
        slots = []
        fixed_param, fixed_macro = Mapping::FIXED_OUTPUTS[name]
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
            inputs << input
            count.times { slots << [:input, inputs.size - 1, it] }
            i += count
            next
          end
          i += 1
        end
        returned = returned_of(function, mapping, fixed_param)
        check_written(returned, name) if outputs.any? { it.kind == :capped }
        new(name:, inputs:, outputs:, returned:, slots:)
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
        if Mapping::LISTS.key?(target.name) || target.name == 'nk_strings_t'
          return Output.new(kind: target.name == 'nk_strings_t' ? :strings : :list, param:,
                            type: mapping.named_type(target.name), elem: nil, cap: nil, fixed: nil)
        end
        type = mapping.value_type(target)
        raise Unsupported, "#{where} is out of the outputs of Naraku::C" if type.is_a?(Types::FixedArray)

        Output.new(kind: :value, param:, type:, elem: nil, cap: nil, fixed: nil)
      end

      def self.input_of(params, i, mapping, where)
        type = params[i].type
        after = params[i + 1]
        return [Input.new(kind: :value, type: mapping.value_type(type), object: nil, params: [params[i]]), 1] unless type.pointer?
        raise Unsupported, "#{where} is out of the parameters of Naraku::C" unless type.pointers == 1

        target = type.target
        if type.const && type.name == 'uint8_t' && after && after.type.text.strip == 'const uint8_t *' && after.name.to_s.end_with?('_end')
          return [Input.new(kind: :bytes_end, type: Types::STRING, object: nil, params: params[i, 2]), 2]
        end

        if type.const && after && after.type.name == 'size_t' && !after.type.pointer?
          elem = mapping.value_type(target)
          kind, array = type.name == 'uint8_t' ? [:bytes, Types::STRING] : [:array, Types::Array.new(elem)]
          return [Input.new(kind:, type: array, object: nil, params: params[i, 2]), 2]
        end

        struct = mapping.headers.struct(type.name)
        raise Unsupported, "#{where} is out of the parameters of Naraku::C" unless struct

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
        return Returned.new(kind: :error, type: mapping.error_type, c: 'nk_error_t') if type.name == 'nk_error_t' && !type.pointer?
        return Returned.new(kind: :value, type: mapping.value_type(type), c: type.text.strip) unless type.pointer?

        struct = type.pointers == 1 && mapping.headers.struct(type.name)
        raise Unsupported, "#{function.name} returns #{type}, out of the returns of Naraku::C" unless struct

        if struct.complete? && type.const
          Returned.new(kind: :struct, type: mapping.named_type(type.name), c: type.text.strip)
        else
          Returned.new(kind: :object, type: Types::Optional.new(mapping.object(type.name)), c: type.text.strip)
        end
      end
    end
  end
end
