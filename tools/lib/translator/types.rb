# frozen_string_literal: true

module Translator
  # The types of the translated Ruby, each with its C type. Ruby keeps its
  # values as they are (an Integer, `true`, a Symbol, an Array, a Struct);
  # the types say what they are in C.
  module Types
    # An integer of C: `name` is its RBS alias (`u32`), `c` its C type, and
    # `min`..`max` its values.
    Int = Data.define(:name, :c, :min, :max) do
      def to_s = name.to_s
      def signed? = min.negative?
      def include?(range) = min <= range.begin && range.end <= max
      def range = min..max
      def wide? = max > 0xFFFF_FFFF
    end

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

    # The narrowest type of `candidates` that has the values of `range`.
    def self.int_for(range, candidates = INTS.values) = candidates.find { it.include?(range) }

    # The type of an integer literal: no C type of its own until the context
    # gives one.
    Literal = Data.define(:value) do
      def to_s = "literal #{value}"
    end

    # A simple type: `bool`, `void`, or `error_code` (`nk_error_t`).
    Simple = Data.define(:name, :c) do
      def to_s = name.to_s
    end

    BOOL = Simple.new(:bool, 'bool')
    VOID = Simple.new(:void, 'void')
    ERROR_CODE = Simple.new(:error_code, 'nk_error_t')

    # An enumeration of symbols (`type kind = :a | :b`): a C enum whose
    # constants are `prefix` and the names of the symbols in capitals.
    Enum = Data.define(:name, :c, :prefix, :symbols, :doc) do
      def to_s = name.to_s
      def constant(symbol) = "#{prefix}_#{symbol.to_s.upcase}"
    end

    # A tuple (`type range = [u32, u32]`), an Array in Ruby: a C struct whose
    # fields are named by the annotation `%a{fields: ...}`.
    Tuple = Data.define(:name, :c, :fields, :types, :doc) do
      def to_s = name.to_s
      def field_type(name) = types[fields.index(name)]
    end

    # A Struct of Ruby (`Struct.new(:a, :b)` with the types of its members):
    # a C struct. `docs` are the comments of the members.
    Record = Data.define(:name, :c, :fields, :types, :docs, :doc) do
      def to_s = name.to_s
      def field_type(name) = types[fields.index(name)]
    end

    # An Array of Ruby: an array of the arena of the compiler in C, which a
    # value of the type points to (as an Array of Ruby is a reference).
    Array = Data.define(:elem) do
      def to_s = "Array[#{elem}]"
      def c = "#{Types.c_stem(elem)}_array_t"
      def c_value = "#{c}*"
    end

    # An instance of a translated class: a C struct of its instance
    # variables, which `self` points to.
    Instance = Data.define(:klass) do
      def to_s = klass.name
      def c = klass.c_struct
    end

    # The stem of the C names of the arrays of `type` (`ink_u32`,
    # `ink_code_range`, `ink_u32_array`).
    def self.c_stem(type)
      case type
      when Int, Simple then "ink_#{type.name}"
      when Array then "#{c_stem(type.elem)}_array"
      else type.c.delete_suffix('_t')
      end
    end

    # The C type of a value of `type` (a variable, a parameter, a field).
    def self.c_value(type)
      case type
      when Array then type.c_value
      when Instance then "#{type.c}*"
      else type.c
      end
    end

    # Whether a value of `type` is a C pointer to an object of the arena
    # (shared as the Ruby object is), not a value that is copied.
    def self.reference?(type) = type.is_a?(Array) || type.is_a?(Instance)

    # The zero value of `type` in C, for a variable declared before its
    # first assignment.
    def self.c_zero(type)
      case type
      when Int then '0'
      when Simple then type == BOOL ? 'false' : '0'
      when Enum then type.constant(type.symbols.first)
      when Array, Instance then 'NULL'
      else "(#{type.c}){0}"
      end
    end
  end
end
