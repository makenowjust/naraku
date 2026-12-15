# frozen_string_literal: true

require_relative 'names'

module Kikyo
  # The types of the translated Ruby, each with its C type.
  module Types
    # `enumerators` is nil but for an enum of the C API that is not of flags.
    Int = Data.define(:name, :c, :min, :max, :stem, :enumerators) do
      def initialize(name:, c:, min:, max:, stem: "ink_#{name}", enumerators: nil) = super

      def to_s = name.to_s
      def signed? = min.negative?
      def include?(range) = min <= range.begin && range.end <= max
      def range = min..max
      def wide? = max > 0xFFFF_FFFF
    end

    BOUNDS = {
      'uint8_t' => %w[0 UINT8_MAX], 'uint16_t' => %w[0 UINT16_MAX], 'uint32_t' => %w[0 UINT32_MAX],
      'uint64_t' => %w[0 UINT64_MAX], 'int32_t' => %w[INT32_MIN INT32_MAX], 'int64_t' => %w[INT64_MIN INT64_MAX],
      'size_t' => %w[0 SIZE_MAX]
    }.freeze

    INTS = {
      u8: Int.new(:u8, 'uint8_t', 0, 0xFF),
      u16: Int.new(:u16, 'uint16_t', 0, 0xFFFF),
      u32: Int.new(:u32, 'uint32_t', 0, 0xFFFF_FFFF),
      u64: Int.new(:u64, 'uint64_t', 0, 0xFFFF_FFFF_FFFF_FFFF),
      i32: Int.new(:i32, 'int32_t', -0x8000_0000, 0x7FFF_FFFF),
      i64: Int.new(:i64, 'int64_t', -0x8000_0000_0000_0000, 0x7FFF_FFFF_FFFF_FFFF),
      usize: Int.new(:usize, 'size_t', 0, 0xFFFF_FFFF_FFFF_FFFF),
    }.freeze

    I64 = INTS.fetch(:i64)
    USIZE = INTS.fetch(:usize)

    def self.int_for(range, candidates = INTS.values) = candidates.find { it.include?(range) }

    # An integer literal, which has no C type until the context gives one.
    Literal = Data.define(:value) do
      def to_s = "literal #{value}"
    end

    Simple = Data.define(:name, :c) do
      def to_s = name.to_s
    end

    BOOL = Simple.new(:bool, 'bool')
    VOID = Simple.new(:void, 'void')
    C_ERROR = Simple.new(:'Naraku::C::Error', 'nk_error_t')

    # `extern`: of an enum of the C API (`%a{kikyo:c_enum: X_t}`), which Kikyo does not write.
    # `nil` of `T?` is `none`, the value after the symbols, or after the enumerators of an enum of the C API.
    Enum = Data.define(:name, :c, :stem, :prefix, :symbols, :doc, :extern, :none) do
      def initialize(symbols:, extern: false, none: symbols.size, **) = super
      def to_s = name.to_s
      def constant(symbol) = "#{prefix}_#{symbol.to_s.upcase}"
    end

    Tuple = Data.define(:name, :c, :stem, :fields, :types, :doc) do
      def to_s = name.to_s
      def field_type(name) = types[fields.index(name)]
    end

    # A struct of the C API (`extern`) is a Hash in Ruby.
    Record = Data.define(:name, :c, :stem, :fields, :types, :docs, :doc, :extern, :data) do
      def to_s = name.to_s
      def field_type(name) = types[fields.index(name)]
      def short_name = name.split('::').last
      def immutable? = extern || data
    end

    # The first symbol of `tag`, `:none`, is that of `nil`.
    Union = Data.define(:name, :c, :stem, :variants, :tag, :doc) do
      def to_s = name.to_s
      def symbol_of(record) = Names.snake(record.short_name).to_sym
      def member_of(record) = Names.local_name(symbol_of(record))
      def variant_named(symbol) = variants.find { symbol_of(it) == symbol }
    end

    # `int` is the C integer of a set of the C API (`X_set_t`), whose value is the bits themselves.
    Bits = Data.define(:name, :c, :stem, :width, :doc, :int) do
      def initialize(name:, c:, stem:, width:, doc:, int: false) = super

      def to_s = name.to_s
      def words = (width + 63) / 64
      def max = (1 << width) - 1
    end

    # In C, `nil` of an integer of 32 bits or less is the largest value of 64 bits, and `nil` of `usize?` is
    # `SIZE_MAX`, which a size or an index never is. An integer of 64 bits but `usize` has no `T?`.
    Optional = Data.define(:inner) do
      def to_s = "#{inner}?"
      def boxed? = inner.is_a?(Tuple) || inner.is_a?(Record)
      def widened? = inner.is_a?(Int) && !inner.wide?
      # A value of `T` is asserted not to be `nil` where it becomes one of `T?`.
      def sentinel? = inner == USIZE
      def pointer? = POINTERS.any? { inner.is_a?(it) } || inner.is_a?(Opaque)

      def c
        if boxed? then "#{Types.c_stem(inner)}_optional_t"
        elsif widened? then inner.signed? ? 'int64_t' : 'uint64_t'
        else Types.c_value(inner)
        end
      end
    end

    Opaque = Data.define(:name, :c, :stem) do
      def to_s = name.to_s
    end

    FixedArray = Data.define(:elem, :length) do
      def to_s = "#{elem}[#{length}]"
    end

    # A field of a struct of the C API that points to the items, whose number is the field `len_field`.
    PointerArray = Data.define(:elem, :len_field) do
      def to_s = "#{elem}*"
    end

    Unsupported = Data.define(:c) do
      def to_s = c
    end

    Array = Data.define(:elem) do
      def to_s = "Array[#{elem}]"
      def c = "#{Types.c_stem(elem)}_array_t"
      def c_value = "#{c}*"
    end

    # The value of `freeze` of a new array, whose struct and items are one
    # object. It is never changed, and goes where an Array goes.
    class FrozenArray < Array
      def to_s = "frozen Array[#{elem}]"
    end

    def self.thawed(type) = type.is_a?(FrozenArray) ? Array.new(type.elem) : type

    Variable = Data.define(:name) do
      def to_s = name.to_s
    end

    def self.variables(type)
      case type
      when Variable then [type.name]
      when Array, Set then variables(type.elem)
      when Optional then variables(type.inner)
      when Map then variables(type.key) | variables(type.value)
      else []
      end
    end

    def self.substitute(type, bindings)
      case type
      when Variable then bindings.fetch(type.name)
      when Array then Array.new(substitute(type.elem, bindings))
      when Set then Set.new(substitute(type.elem, bindings))
      when Optional then Optional.new(substitute(type.inner, bindings))
      when Map then Map.new(substitute(type.key, bindings), substitute(type.value, bindings))
      else type
      end
    end

    Str = Data.define do
      def to_s = 'String'
      def stem = 'ink_u8_array'
      def c = 'ink_u8_array_t'
      def c_value = "#{c}*"
    end

    STRING = Str.new

    def self.storage(type)
      case type
      when Str then Array.new(INTS.fetch(:u8))
      when Array then Array.new(storage(type.elem))
      else type
      end
    end

    Map = Data.define(:key, :value) do
      def to_s = "Hash[#{key}, #{value}]"
      def c = "#{Types.c_stem(key)}_to_#{Types.c_stem(value).delete_prefix('ink_')}_map_t"
      def c_value = "#{c}*"
      def entry_c = c.sub(/_map_t\z/, '_map_entry_t')
    end

    Set = Data.define(:elem) do
      def to_s = "Set[#{elem}]"
      def key = elem
      def c = "#{Types.c_stem(elem)}_set_t"
      def c_value = "#{c}*"
      def entry_c = Types.c_value(elem)
    end

    Instance = Data.define(:klass) do
      def to_s = klass.name
      def c = klass.c_struct
    end

    def self.c_stem(type)
      case type
      when Simple then "ink_#{type.name}"
      when Array then "#{c_stem(type.elem)}_array"
      when Optional then "#{c_stem(type.inner)}_optional"
      when Map, Set then type.c.delete_suffix('_t')
      when Instance then type.klass.c_prefix
      else type.stem
      end
    end

    def self.c_value(type)
      case type
      when Array, Map, Set, Str then type.c_value
      when Instance then "#{type.c}*"
      else type.c
      end
    end

    POINTERS = [Array, Str, Map, Set, Instance].freeze

    def self.optional_of?(type)
      return !type.wide? || type == USIZE if type.is_a?(Int)

      return !type.int && !(type.width % 64).zero? if type.is_a?(Bits)

      [Union, Tuple, Record, Enum, Opaque, *POINTERS].any? { type.is_a?(it) }
    end

    def self.reference?(type) = [Array, Map, Set, Instance, Str].any? { type.is_a?(it) }

    def self.arena?(type)
      case type
      when *POINTERS then true
      when Tuple, Record then type.types.any? { arena?(it) }
      when Union then type.variants.any? { arena?(it) }
      when Optional then arena?(type.inner)
      else false
      end
    end

    def self.c_zero(type)
      case type
      when Int then '0'
      when Simple then type == BOOL ? 'false' : '0'
      when Enum then type.constant(type.symbols.first)
      when Array, Map, Set, Instance, Opaque, Str then 'NULL'
      when Optional then c_nil(type)
      else "(#{type.c}){0}"
      end
    end

    def self.c_nil(type)
      inner = type.inner
      case inner
      when Int then BOUNDS.fetch(type.c)[1]
      when Enum then "(#{inner.c})#{inner.none}"
      when Bits
        words = ::Array.new(inner.words) { it == inner.width / 64 ? "UINT64_C(1) << #{inner.width % 64}" : '0' }
        "(#{inner.c}){{#{words.join(', ')}}}"
      when Union then "(#{inner.c}){.tag = #{inner.tag.constant(:none)}}"
      when Opaque, *POINTERS then 'NULL'
      else "(#{type.c}){.present = false}"
      end
    end

    def self.hashable?(type)
      case type
      when Int, Enum, Str, Bits then true
      when Simple then type == BOOL
      when Tuple, Record then type.types.all? { hashable?(it) }
      when Array then hashable?(type.elem)
      when Optional then type.inner.is_a?(Int)
      else false
      end
    end

    # Whether the values of `type` are compared by `==` of C.
    def self.scalar?(type)
      type.is_a?(Int) || type.is_a?(Enum) || type == BOOL || (type.is_a?(Optional) && (type.inner.is_a?(Int) || type.inner.is_a?(Enum)))
    end
  end
end
