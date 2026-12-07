# frozen_string_literal: true

require_relative 'headers'
require_relative 'types'

module Kikyo
  # The namespaces of the C API, `Naraku::C` (of the names of `nk_`) and
  # `Naraku::Internal` (of the names of `ink_`), which the translated methods
  # call as the extension defines them in Ruby (the rule of `Init_naraku` in
  # ext/naraku/naraku.c): their constants, functions, types and classes are
  # those of the headers (`Headers`), answered when they are asked for, with
  # no declarations of their own. `Program` puts them in `Naraku`, where the
  # constants of the translated files find them (`C::SCHEME_UTF_8`).
  class CApi
    # An error of a declaration of the headers that Kikyo does not translate,
    # which the caller raises at its line.
    class Unsupported < StandardError; end

    # A table of a namespace whose values are answered by a block when they
    # are asked for (and kept).
    class Table
      def initialize(&lookup)
        @lookup = lookup
        @values = {}
      end

      def [](key) = @values.fetch(key) { @values[key] = @lookup.call(key) }
      def key?(key) = !self[key].nil?
    end

    # A constant: an enumerator (of the type of its enum) or a macro of an
    # integer (of the narrowest type of its value), and its C name.
    Constant = Data.define(:name, :type, :value, :c)

    attr_reader :names, :parent, :prefix, :mapping, :constants, :aliases, :records

    # `prefix` is that of the C names (`nk` or `ink`); `mapping` the types of
    # the C API (`CApi::Mapping`), shared by the namespaces.
    def initialize(names, parent, prefix, mapping)
      @names = names
      @parent = parent
      @prefix = prefix
      @mapping = mapping
      # `C::NAME`: the enumerator or the macro `NK_NAME`.
      @constants = Table.new { mapping.constant("#{prefix.upcase}_#{it}") }
      # `C::NAME_t` in a type: the type `nk_NAME_t`; `C::range`: a range of
      # codes (`nk_range_t`).
      @aliases = Table.new do |name|
        if name == :range then Mapping::RANGE
        elsif name.end_with?('_t') then mapping.named_type("#{prefix}_#{name}")
        end
      end
      # `C::Name`: an object of `nk_name_t`.
      @records = Table.new { mapping.object("#{prefix}_#{Kikyo.snake(it)}_t") }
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

    # The signature of the function `NAME` of the namespace (`nk_NAME`), or
    # nil.
    def function(name) = @mapping.function("#{prefix}_#{name}")

    # The struct `nk_NAME_t` that an object of `C.NAME_t(object)` points to,
    # or nil.
    def object_struct(name)
      c = "#{prefix}_#{name}"
      record = @mapping.named_type(c) if @mapping.headers.struct(c)&.complete?
      record.is_a?(Types::Record) ? record : nil
    end

    # The types of the C API in Kikyo, of the declarations of the headers.
    class Mapping
      # The integers of the headers.
      INTS = {
        'uint8_t' => :u8, 'uint16_t' => :u16, 'uint32_t' => :u32, 'uint64_t' => :u64, 'int32_t' => :i32,
        'int64_t' => :i64, 'size_t' => :usize
      }.freeze

      # A range of codes, from `first` to `last` (`nk_range_t`, of which
      # `nk_ranges_t` is made): a Range of Ruby (`first..last`), read by
      # `first` and `last`, and a tuple in C of the struct of the headers.
      RANGE = Types::Tuple.new(name: 'Naraku::C::range', c: 'nk_range_t', stem: 'ink_range', fields: %i[first last],
                               types: [Types::INTS.fetch(:u32)] * 2, doc: [])

      # `nk_strings_t`: an Array of Arrays of codes.
      STRINGS = Types::Array.new(Types::Array.new(Types::INTS.fetch(:u32)))

      # The outputs that are a fixed array of the most elements, without a
      # capacity: the function, its parameter, and the macro of the most
      # elements. The returned `size_t` is the number written, which is not
      # a result.
      FIXED_OUTPUTS = {
        'nk_encoding_fold' => %w[out_codes NK_MAX_FOLD_LEN],
        'nk_encoding_unfold' => %w[out_items NK_MAX_UNFOLD_ITEMS],
        'nk_encoding_unfold_exact' => %w[out_items NK_MAX_UNFOLD_ITEMS],
      }.freeze

      # The names of the classes of the namespaces of the prefixes.
      NAMESPACES = { 'nk' => 'Naraku::C', 'ink' => 'Naraku::Internal' }.freeze

      attr_reader :headers

      # `referenced`: the C names of the constants that the translated files
      # write (`NK_NAME` of `C::NAME`), whose macros are evaluated at once.
      def initialize(headers, referenced: [])
        @headers = headers
        @referenced = referenced
        @types = {}
        @functions = {}
        @objects = {}
      end

      # The constant of the C name `c`: an enumerator or a macro of an integer,
      # or nil.
      def constant(c)
        if (found = @headers.enumerator(c))
          enum, value = found
          type = enum ? named_type(enum.name) : Types.int_for(value..value)
          return Constant.new(name: c, type:, value:, c:)
        end
        return nil unless @headers.macro?(c)

        value = @headers.macro_values([*@referenced.select { @headers.macro?(it) }, c])[c]
        raise Unsupported, "#{c} is not a macro of an integer" unless value.is_a?(Integer)

        type = Types.int_for(value..value) or raise Unsupported, "#{c} is #{value}, out of the integers of Kikyo"
        Constant.new(name: c, type:, value:, c:)
      end

      # The type of a typedef of the headers (`nk_case_fold_t`), or nil.
      def named_type(c)
        @types.fetch(c) do
          @types[c] = nil
          @types[c] = resolve_named(c)
        end
      end

      # The error codes, `nk_error_t`.
      def error_type = named_type('nk_error_t')

      # The type of an object of the C API (`C::Encoding`) of the struct `c`
      # (`nk_encoding_t`): a pointer to it, const if every parameter of the
      # headers that points to it is; or nil.
      def object(c)
        return nil unless @headers.struct(c)

        @objects[c] ||= begin
          pointers = @headers.functions.each_value.flat_map(&:params).map(&:type).select { it.name == c && it.pointer? }
          const = !pointers.empty? && pointers.all?(&:const)
          prefix = c[/\A[a-z]+/]
          class_name = c.delete_prefix("#{prefix}_").delete_suffix('_t').split('_').map(&:capitalize).join
          Types::Opaque.new(name: "#{NAMESPACES.fetch(prefix)}::#{class_name}", c: "#{'const ' if const}#{c}*", stem: stem(c))
        end
      end

      # The signature of the function `c` (`nk_encoding_fold`), or nil.
      def function(c)
        return @functions[c] if @functions.key?(c)

        found = @headers.function(c)
        @functions[c] = found && Signature.of(found, self)
      end

      # The type of a value of the C type `type` (a `Headers::Type`) that is
      # not a pointer: an integer, a `bool`, an enum, a struct, or a fixed
      # array of them (of a field). Raises `Unsupported` for another.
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
        unsupported.call unless found.is_a?(Types::Int) || found.is_a?(Types::Record) || found == Types::BOOL
        found
      end

      # The type of the field of a struct: the value type, or `Unsupported`
      # where Kikyo does not translate it (a field that the translated
      # methods do not read).
      def field_type(type)
        value_type(type)
      rescue Unsupported
        Types::Unsupported.new(type.text)
      end

      # The stem of the C names of the types made of the C type `c`
      # (`ink_case_fold` of `nk_case_fold_t`).
      def stem(c) = "ink_#{c.sub(/\A(?:nk|ink)_/, '').delete_suffix('_t')}"

      # The name of the type `c` in Kikyo (`Naraku::C::case_fold_t`).
      def kikyo_name(c)
        prefix = c[/\A[a-z]+/]
        "#{NAMESPACES.fetch(prefix)}::#{c.delete_prefix("#{prefix}_")}"
      end

      private

      def resolve_named(c)
        case c
        when 'nk_range_t' then return RANGE
        when 'nk_ranges_t' then return Types::Array.new(RANGE)
        when 'nk_strings_t' then return STRINGS
        when 'nk_pbuf_t' then return Types::STRING
        end
        if (enum = @headers.enum(c))
          return enum_type(enum)
        end

        if (struct = @headers.struct(c))
          return nil unless struct.complete?

          record = Types::Record.new(name: kikyo_name(c), c:, stem: stem(c), fields: struct.fields.map { it.name.to_sym },
                                     types: [], docs: struct.fields.map { [] }, doc: [], extern: true, data: false)
          # The record is known before its fields, which may be of it.
          @types[c] = record
          struct.fields.each { record.types << field_type(it.type) }
          return record
        end
        typedef = @headers.typedef(c) or return nil
        begin
          type = value_type(typedef)
        rescue Unsupported
          return nil
        end
        type
      end

      # An enum: an integer of the C type of the enum, whose values are those
      # of its enumerators, or, if each is a bit of its own (flags), their
      # combinations.
      def enum_type(enum)
        values = enum.enumerators.values
        flags = !values.empty? && values.uniq.size == values.size && values.all? { it.positive? && it.nobits?(it - 1) }
        min, max = flags ? [0, values.reduce(:|)] : values.minmax
        Types::Int.new(name: kikyo_name(enum.name).to_sym, c: enum.name, min: min || 0, max: max || 0, stem: stem(enum.name),
                       enumerators: flags ? nil : enum.enumerators)
      end
    end

    # How a function of the C API is called from the Ruby (the rule of
    # `Naraku::C`): its arguments are the inputs, those of the parameters but
    # the outputs (`out_*`), and its results are the returned value (unless
    # `void`, an error code, or the number of a fixed output) and then the
    # outputs. A function that returns an error code raises
    # `Naraku::C::Error` in Ruby for one but `NK_SUCCESS`, which its call
    # returns in C, as the error of an allocation.
    #
    # `slots` are the C arguments in the order of the parameters: `[:input,
    # i, part]` (the part `part` of the input `i`; a String or an Array is a
    # pointer and its length, two parts) or `[:output, j]` (`[:output, j,
    # part]` of a view, the pointer to its elements and their number).
    Signature = Data.define(:name, :inputs, :outputs, :returned, :slots) do
      # The types of the results.
      def results = [*(returned.result? ? [returned.type] : []), *outputs.map(&:type)]

      # Whether the call may fail: it returns an error code, or allocates in
      # the arena (an output that is an Array or a String, or a conversion of
      # one).
      def fallible? = error? || outputs.any?(&:allocates?)

      # Whether the call needs statements before and after it (the check of
      # its error, and the variables of its outputs).
      def statements? = error? || !outputs.empty?

      # Whether it returns an error code (`nk_error_t`).
      def error? = returned.kind == :error

      def to_s = name
    end

    # An input of a function, of the Ruby type `type`: `:value` (an integer, a
    # `bool`, an enum, a struct, an object), `:pointer` (a `const T*` of a
    # struct without a length: a Hash, or an object that points to one,
    # `object`), `:bytes` (a `const uint8_t*` and a length, or `:bytes_end`,
    # two pointers: a String), `:array` (a `const T*` and a length: an Array),
    # `:pbuf` (a `const nk_pbuf_t*`: a String), or `:cap` (the capacity of an
    # output: a `usize`). `params` are its C parameters.
    Input = Data.define(:kind, :type, :object, :params)

    # An output of a function (`out_*`), of the Ruby type `type`: `:capped`
    # (an Array or a String of the capacity of the input `cap`, of the
    # elements of the C type `elem`, as many as the total, that the function
    # returns, or the `written` of the struct that it returns, `total`, if not
    # more than the capacity), `:fixed` (an Array of the number returned, of
    # the elements `elem`, at most the macro `fixed`), `:view` (an Array of
    # the elements `elem` of C that a `const T**` and the `size_t*` after it
    # give, read in place, not copied), `:value` (a C value, an integer or a
    # struct), `:ranges` (`nk_ranges_t`, an Array of its ranges read in place
    # as a view is) or `:strings` (`nk_strings_t`).
    Output = Data.define(:kind, :param, :type, :elem, :cap, :fixed, :total) do
      def allocates? = %i[capped fixed view ranges strings].include?(kind)
    end

    # The value that a function returns: `:value` (of `type`), `:struct` (a
    # `const T*` of a struct, which is the struct `type`), `:object` (a pointer
    # to an object, `type` a `T?` as it may be `NULL`), `:count` (the number
    # of the elements of a fixed output, not a result), `:error` (an error
    # code, not a result) or `:void`.
    Returned = Data.define(:kind, :type, :c) do
      def result? = %i[value struct object].include?(kind)
    end

    class Signature
      # The signature of `function` (a `Headers::Function`). Raises
      # `Unsupported` for a parameter or a return out of the forms of
      # `Naraku::C`.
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
              outputs << Output.new(kind: :view, param:, type: Types::Array.new(elem), elem:, cap: nil, fixed: nil, total: nil)
              slots << [:output, outputs.size - 1, 0] << [:output, outputs.size - 1, 1]
              i += 2
              next
            end
            raise Unsupported, "#{where} is an output, a pointer" unless type.pointers == 1 && !type.const

            target = type.target
            if param.name == fixed_param
              elem = mapping.value_type(target)
              outputs << Output.new(kind: :fixed, param:, type: Types::Array.new(elem), elem:, cap: nil, fixed: fixed_macro,
                                    total: nil)
            elsif after&.name == 'cap' && after.type.name == 'size_t' && !after.type.pointer?
              elem = mapping.value_type(target)
              raise Unsupported, "#{where} has a capacity: it is of integers or structs" if elem.is_a?(Types::FixedArray)

              array = elem == Types::INTS.fetch(:u8) ? Types::STRING : Types::Array.new(elem)
              inputs << Input.new(kind: :cap, type: Types::USIZE, object: nil, params: [after])
              outputs << Output.new(kind: :capped, param:, type: array, elem:, cap: inputs.size - 1, fixed: nil, total: nil)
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
        outputs = outputs.map { it.kind == :capped ? it.with(total: total_of(returned, name)) : it }
        new(name:, inputs:, outputs:, returned:, slots:)
      end

      # Whether the output of the type `type` and the parameter `after` are a
      # view: the pointer to the elements of C (`const T** out_*`) and their
      # number (`size_t* out_*`).
      def self.view_of?(type, after)
        type.pointers == 2 && type.const && after&.name.to_s.start_with?('out_') && after.type.name == 'size_t' &&
          after.type.pointers == 1 && !after.type.const
      end

      # The total of the elements of an output with a capacity: the returned
      # `size_t` (`:returned`), or the field `written` of the returned struct
      # (`:written`).
      def self.total_of(returned, name)
        if returned.kind == :value
          return :returned if returned.type == Types::USIZE
          return :written if returned.type.is_a?(Types::Record) && returned.type.fields.include?(:written)
        end
        raise Unsupported, "#{name} has an output with a capacity, but returns no total (a size_t or a written)"
      end

      # An output that is a C value: an integer, a struct, `nk_ranges_t` or
      # `nk_strings_t`.
      def self.output_value(target, param, mapping, where)
        case target.name
        when 'nk_ranges_t', 'nk_strings_t'
          return Output.new(kind: target.name == 'nk_ranges_t' ? :ranges : :strings, param:,
                            type: mapping.named_type(target.name), elem: nil, cap: nil, fixed: nil, total: nil)
        end
        type = mapping.value_type(target)
        raise Unsupported, "#{where} is out of the outputs of Naraku::C" if type.is_a?(Types::FixedArray)

        Output.new(kind: :value, param:, type:, elem: nil, cap: nil, fixed: nil, total: nil)
      end

      # The input of the parameters from `params[i]`, and their number.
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
        return [Input.new(kind: :pbuf, type: Types::STRING, object: nil, params: [params[i]]), 1] if type.name == 'nk_pbuf_t'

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
