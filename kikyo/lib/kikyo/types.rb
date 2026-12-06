# frozen_string_literal: true

module Kikyo
  # The types of the translated Ruby, each with its C type. Ruby keeps its
  # values as they are (an Integer, `true`, a Symbol, an Array, a Struct);
  # the types say what they are in C.
  module Types
    # An integer of C: `name` is its RBS alias (`u32`), `c` its C type,
    # `min`..`max` its values, and `stem` the beginning of the C names of the
    # types made of it (its arrays, `ink_u32`). An enum of the C API
    # (`nk_node_type_t`) is an integer of its enumerators: `enumerators` are
    # their C names and their values (nil for another integer, and for an enum
    # of flags, whose values are their combinations).
    Int = Data.define(:name, :c, :min, :max, :stem, :enumerators) do
      def initialize(name:, c:, min:, max:, stem: "ink_#{name}", enumerators: nil) = super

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

    # A simple type: `bool`, `void`, or the error of the C API.
    Simple = Data.define(:name, :c) do
      def to_s = name.to_s
    end

    BOOL = Simple.new(:bool, 'bool')
    VOID = Simple.new(:void, 'void')
    # The error that `rescue Naraku::C::Error => e` rescues (`e`): the error
    # code that the function of the C API returned, which `e.code` reads.
    C_ERROR = Simple.new(:'Naraku::C::Error', 'nk_error_t')

    # An enumeration of symbols (`type kind = :a | :b`): a C enum whose
    # constants are `prefix` and the names of the symbols in capitals.
    # `stem` begins the C names of the types made of it (its arrays).
    Enum = Data.define(:name, :c, :stem, :prefix, :symbols, :doc) do
      def to_s = name.to_s
      def constant(symbol) = "#{prefix}_#{symbol.to_s.upcase}"
    end

    # A tuple (`type range = [u32, u32]`), an Array in Ruby: a C struct whose
    # fields are named by the annotation `%a{fields: ...}`.
    Tuple = Data.define(:name, :c, :stem, :fields, :types, :doc) do
      def to_s = name.to_s
      def field_type(name) = types[fields.index(name)]
    end

    # A Struct of Ruby (`Struct.new(:a, :b)` with the types of its members):
    # a C struct. `docs` are the comments of the members. A struct of the C
    # API (`extern`, `nk_case_fold_t`) is a Hash of Ruby, whose fields are
    # not written (`merge` makes another), and a Data of the translated Ruby
    # (`data`, `Data.define(:a, :b)`) is not either.
    Record = Data.define(:name, :c, :stem, :fields, :types, :docs, :doc, :extern, :data) do
      def to_s = name.to_s
      def field_type(name) = types[fields.index(name)]
      def short_name = name.split('::').last
      def immutable? = extern || data
    end

    # A union of the classes of Data (`type op = Str | CharSet`): a C struct of
    # a tag, which tells the class of the value, and a C union of the fields
    # of the classes (`as`, by the names of the classes in snake case). `tag`
    # is the enum of the tags (an `Enum`), whose first symbol, `:none`, is that
    # of `nil` (of `T?`), and the others those of `variants` in their order.
    Union = Data.define(:name, :c, :stem, :variants, :tag, :doc) do
      def to_s = name.to_s
      def symbol_of(record) = Kikyo.snake(record.short_name).to_sym
      def member_of(record) = CCode.local_name(symbol_of(record))
      def variant_named(symbol) = variants.find { symbol_of(it) == symbol }
    end

    # A set of `width` bits, an Integer of Ruby from 0 below `2 ** width`
    # (`%a{bits: 257} type byte_set = Integer`): a C struct of the words of
    # 64 bits of its bits (`words`, from the bit 0), by value, with the
    # functions of the operations of the bits in the header.
    Bits = Data.define(:name, :c, :stem, :width, :doc) do
      def to_s = name.to_s
      def words = (width + 63) / 64
      def max = (1 << width) - 1
    end

    # A value or `nil` (`T?`). In C, an integer of 32 bits or less is held
    # in one of 64 bits (`u32?` in `uint64_t`), whose largest value, out of
    # those of `T`, is `nil`; `nil` of `usize?` is `SIZE_MAX`, which a size or
    # an index never is (a value of `usize` is asserted to be another); `nil`
    # of a union has the tag `:none`; a tuple or a Struct is in a struct
    # with whether it is there (`present` and `value`); and `nil` of an Array,
    # a String, a Hash, a Set or an instance is `NULL`, which their pointers
    # never are. An
    # integer of 64 bits but `usize` has no value left for `nil`, and no `T?`.
    Optional = Data.define(:inner) do
      def to_s = "#{inner}?"
      def boxed? = inner.is_a?(Tuple) || inner.is_a?(Record)
      # Whether the integer is held in a wider type of 64 bits.
      def widened? = inner.is_a?(Int) && !inner.wide?
      # Whether `nil` is a value of the C type of `T` (`SIZE_MAX`), which a
      # value of `T` is asserted not to be where it becomes one of `T?`.
      def sentinel? = inner == USIZE
      # Whether `nil` is `NULL` (a pointer to an object of the arena, or to an
      # object of the C API).
      def pointer? = POINTERS.any? { inner.is_a?(it) } || inner.is_a?(Opaque)

      def c
        if boxed? then "#{Types.c_stem(inner)}_optional_t"
        elsif widened? then inner.signed? ? 'int64_t' : 'uint64_t'
        else Types.c_value(inner)
        end
      end
    end

    # An object of the C API that a translated method only passes to its
    # functions, and whose struct it reads (an encoding, `C::Encoding`): `c`
    # is the C type of its values, a pointer.
    Opaque = Data.define(:name, :c, :stem) do
      def to_s = name.to_s
    end

    # A field of a struct of the C API that is an array of a fixed length
    # (`uint32_t string[5]`), read as an Array of all its elements.
    FixedArray = Data.define(:elem, :length) do
      def to_s = "#{elem}[#{length}]"
    end

    # A type of the C API that Kikyo does not translate (`c`, a type of C),
    # as that of a field that the translated methods do not read.
    Unsupported = Data.define(:c) do
      def to_s = c
    end

    # An Array of Ruby: an array of the arena of the compiler in C, which a
    # value of the type points to (as an Array of Ruby is a reference).
    Array = Data.define(:elem) do
      def to_s = "Array[#{elem}]"
      def c = "#{Types.c_stem(elem)}_array_t"
      def c_value = "#{c}*"
    end

    # A String of Ruby, of bytes (as `String#b` makes them): an array of `u8`
    # in C (`Array[u8]`, whose C type it shares), but a type of its own, whose
    # methods are those of a String.
    Str = Data.define do
      def to_s = 'String'
      def stem = 'ink_u8_array'
      def c = 'ink_u8_array_t'
      def c_value = "#{c}*"
    end

    STRING = Str.new

    # The type whose C type the header declares for `type`: `Array[u8]` for a
    # String, also in an array.
    def self.storage(type)
      case type
      when Str then Array.new(INTS.fetch(:u8))
      when Array then Array.new(storage(type.elem))
      else type
      end
    end

    # A Hash of Ruby (`Hash[K, V]`): a hash table of the arena in C, whose
    # entries are in the order they were added, as those of a Hash, and which
    # a value of the type points to.
    Map = Data.define(:key, :value) do
      def to_s = "Hash[#{key}, #{value}]"
      def c = "#{Types.c_stem(key)}_to_#{Types.c_stem(value).delete_prefix('ink_')}_map_t"
      def c_value = "#{c}*"
      def entry_c = c.sub(/_map_t\z/, '_map_entry_t')
    end

    # A Set of Ruby (`Set[T]`): a hash table of the arena whose entries are
    # its members, in the order they were added.
    Set = Data.define(:elem) do
      def to_s = "Set[#{elem}]"
      def key = elem
      def c = "#{Types.c_stem(elem)}_set_t"
      def c_value = "#{c}*"
      def entry_c = Types.c_value(elem)
    end

    # An instance of a translated class: a C struct of its instance
    # variables, which `self` points to.
    Instance = Data.define(:klass) do
      def to_s = klass.name
      def c = klass.c_struct
    end

    # The stem of the C names of the arrays of `type` (`ink_u32`,
    # `ink_code_range`, `ink_u32_array`, `ink_usize_optional`).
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

    # The C type of a value of `type` (a variable, a parameter, a field).
    def self.c_value(type)
      case type
      when Array, Map, Set, Str then type.c_value
      when Instance then "#{type.c}*"
      else type.c
      end
    end

    # The types whose `nil` is `NULL`: the Arrays, the Strings, the Hashes,
    # the Sets and the instances of the translated classes.
    POINTERS = [Array, Str, Map, Set, Instance].freeze

    # The types of `T?`: the integers (of 32 bits or less, and `usize`), the
    # unions, the tuples, the Structs, the Arrays, the Strings, the Hashes, the
    # Sets, the instances and the objects of the C API.
    def self.optional_of?(type)
      return !type.wide? || type == USIZE if type.is_a?(Int)

      [Union, Tuple, Record, Opaque, *POINTERS].any? { type.is_a?(it) }
    end

    # Whether a value of `type` is a C pointer to an object of the arena
    # (shared as the Ruby object is), not a value that is copied.
    def self.reference?(type) = [Array, Map, Set, Instance, Str].any? { type.is_a?(it) }

    # Whether a value of `type` has objects of the arena in it: it is one (an
    # Array, a String, a Hash, a Set or an instance), or a tuple, a Struct, a
    # union or a `T?` of a type that has them.
    def self.arena?(type)
      case type
      when *POINTERS then true
      when Tuple, Record then type.types.any? { arena?(it) }
      when Union then type.variants.any? { arena?(it) }
      when Optional then arena?(type.inner)
      else false
      end
    end

    # The zero value of `type` in C, for a variable declared before its
    # first assignment.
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

    # The C of `nil` of `type` (a `T?`).
    def self.c_nil(type)
      inner = type.inner
      case inner
      when Int then CExpressions::BOUNDS.fetch(type.c)[1]
      when Union then "(#{inner.c}){.tag = #{inner.tag.constant(:none)}}"
      when Opaque, *POINTERS then 'NULL'
      else "(#{type.c}){.present = false}"
      end
    end

    # Whether the values of `type` are compared and hashed as the keys of a
    # Hash or the members of a Set are, by their contents: integers, `bool`,
    # enums, Strings, and the tuples, the Structs and the arrays of them.
    def self.hashable?(type)
      case type
      when Int, Enum, Str then true
      when Simple then type == BOOL
      when Tuple, Record then type.types.all? { hashable?(it) }
      when Array then hashable?(type.elem)
      when Optional then type.inner.is_a?(Int)
      else false
      end
    end

    # Whether the values of `type` are compared by `==` of C (not by a
    # function of their contents).
    def self.scalar?(type)
      type.is_a?(Int) || type.is_a?(Enum) || type == BOOL || (type.is_a?(Optional) && type.inner.is_a?(Int))
    end
  end
end
