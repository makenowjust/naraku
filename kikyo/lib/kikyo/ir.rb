# frozen_string_literal: true

require_relative 'types'

module Kikyo
  # The typed representation of the bodies of the methods, which `Checker`
  # makes from the trees of Prism and `CEmitter` writes as C. Every node
  # keeps the node of Prism it is made from (`node`), for the lines and for
  # the checks of the Ruby in the tests (`RubyChecks`).
  #
  # An expression has a `type` (`Types`); an integer one also has `range`,
  # the values it may take (by the types of its operands).
  module IR
    # A local variable of a method (a parameter, a variable, the parameter
    # of a block). `c_name` is its name in C.
    Local = Struct.new(:name, :type, :c_name)

    # A function: a translated method (`decl`, a `MethodDecl`) with its
    # parameters and its body.
    Function = Data.define(:decl, :params, :body, :locals)

    # Expressions.

    IntLit = Data.define(:value, :type, :node) do
      def range = value..value
    end
    BoolLit = Data.define(:value, :node) do
      def type = Types::BOOL
    end
    EnumLit = Data.define(:type, :symbol, :node)
    # A constant of a translated module, or of the C API (`C::SCHEME_UTF_8`,
    # a `CApi::Constant`).
    ConstRef = Data.define(:const, :node) do
      def type = const.type
      def range = const.value..const.value
    end
    LocalRef = Data.define(:local, :node) do
      def type = local.type
    end
    # An instance variable of `self`.
    FieldRef = Data.define(:field, :node) do
      def type = field.type
    end
    # `array[index]`, `array.first`, `array.last` (`index` nil): an element
    # that must be there.
    Element = Data.define(:array, :index, :which, :node) do
      def type = array.type.elem
    end
    # `array.size`, `array.empty?`.
    ArraySize = Data.define(:array, :node) do
      def type = Types::USIZE
    end
    ArrayEmpty = Data.define(:array, :node) do
      def type = Types::BOOL
    end
    # An attribute (`attr_reader`) of an instance of a translated class.
    InstanceField = Data.define(:instance, :field, :node) do
      def type = field.type
    end
    # A field of a tuple (`value[0]`) or of a Struct (`value.name`).
    Member = Data.define(:base, :field, :node) do
      def type = base.type.field_type(field)
    end
    # `+`, `-`, `*`, `/`, `%`. `overflow` is whether the result may be out
    # of `type` (asserted in C, and checked in Ruby by the tests).
    Arith = Data.define(:op, :left, :right, :type, :range, :overflow, :node)
    # A divisor (of `/` or `%`) that may be 0, asserted not to be in C (and
    # checked in Ruby): `range` is that of `value` without 0.
    Divisor = Data.define(:value, :type, :range, :node)
    Compare = Data.define(:op, :left, :right, :node) do
      def type = Types::BOOL
    end
    # `&&` (`:and`), `||` (`:or`).
    Logic = Data.define(:op, :left, :right, :node) do
      def type = Types::BOOL
    end
    Not = Data.define(:operand, :node) do
      def type = Types::BOOL
    end
    # The value of an integer of another type: `cast` if C needs a cast,
    # `check` if the value may be out of the type (asserted in C, and
    # checked in Ruby).
    Convert = Data.define(:value, :type, :range, :cast, :check, :node)
    # `cond ? a : b`, `if cond then a else b end`.
    Choice = Data.define(:cond, :then_value, :else_value, :type, :node) do
      def range
        ranges = [then_value, else_value].map { it.respond_to?(:range) ? it.range : it.type.range }
        ranges.map(&:begin).min..ranges.map(&:end).max
      end
    end
    # `case subject when a then x ... else y end` as a value: `arms` are
    # `[values, expression]`.
    CaseValue = Data.define(:subject, :arms, :else_value, :type, :node)
    # A call of a translated method (`callee`); `receiver` is `self` of an
    # instance method (nil for `self` of the caller).
    Call = Data.define(:callee, :receiver, :args, :node) do
      def type = callee.return_type
      def range = type.range
    end
    NewArray = Data.define(:type, :node)
    # `Array.new(size, value)`.
    FilledArray = Data.define(:type, :size, :value, :node)
    # A copy of an array (`a.dup`, `s.b`), of the type `type`: that of the
    # array, or a String of an array of `u8` (`a.pack('C*')`).
    DupArray = Data.define(:array, :type, :node)
    # A tuple (`[a, b]`) or a Struct (`Name.new(a, b)`).
    Compose = Data.define(:type, :values, :node)
    # `[a, b].max`, `[a, b].min`.
    MinMax = Data.define(:op, :left, :right, :type, :range, :node)
    # `x.bit_length` of an integer that is not negative, of its type.
    BitLength = Data.define(:operand, :type, :range, :node)
    # `odd?`, `even?`, `zero?`, `positive?` of an integer.
    IntTest = Data.define(:test, :operand, :node) do
      def type = Types::BOOL
    end
    # `array.include?(value)`.
    Contains = Data.define(:array, :value, :node) do
      def type = Types::BOOL
    end
    # `array.any? { |x| cond }` (`kind` `:any`, `:all` or `:none`).
    # `a.any? { |x| cond }` (`all?`, `none?`): `params` are the locals of the
    # element, or of the fields of a tuple (`nil` for `_`), as of `Each`.
    Quantified = Data.define(:kind, :array, :params, :cond, :node) do
      def type = Types::BOOL
    end
    # `-value` of an integer, in `type` (`overflow` as of `Arith`).
    Negate = Data.define(:operand, :type, :range, :overflow, :node)
    # `left + right` of two arrays: a new array.
    Concat = Data.define(:left, :right, :node) do
      def type = left.type
    end
    # `array.sort_by { |x| key }`: a sorted copy of the array.
    SortedCopy = Data.define(:array, :block, :node) do
      def type = array.type
    end
    # `array.bsearch_index { |x| cond } || fallback`.
    BsearchIndex = Data.define(:array, :block, :fallback, :range, :node) do
      def type = Types::USIZE
    end
    # `[a, b]` of an Array: a new array of the values.
    ArrayLiteral = Data.define(:type, :elements, :node)
    # `array[start, length]`: a new array of the items from `start` (at most
    # the size of the array), at most `length` of them.
    Slice = Data.define(:array, :start, :length, :node) do
      def type = array.type
    end
    # `Name.new(args)` of a translated class: a new instance, initialized by
    # its `initialize` (`init`, or nil if it has none).
    NewInstance = Data.define(:type, :init, :args, :node)
    # `|`, `&`, `^` and `>>` of integers that are not negative (in `type`,
    # which has the values of `range`). A shift is of fewer bits than those
    # of the type (`check`: asserted in C, and checked in Ruby).
    Bitwise = Data.define(:op, :left, :right, :type, :range, :check, :node)
    # A set of bits of an integer literal (`0`).
    BitsLit = Data.define(:value, :type, :node)
    # `1 << index` of a set of bits: the set of the bit `index`.
    BitsBit = Data.define(:index, :type, :node)
    # `|`, `&`, `^` of two sets of bits, and `>>` of a set by a number of bits.
    BitsOp = Data.define(:op, :left, :right, :node) do
      def type = left.type
    end
    # `allbits?`, `anybits?`, `nobits?` of two sets of bits, and `zero?`
    # (`right` nil).
    BitsTest = Data.define(:test, :left, :right, :node) do
      def type = Types::BOOL
    end
    # The number of the bits of a set (`bits.to_s(2).count('1')`), or the
    # bits but the leading zeros (`bits.bit_length`): `which` is `:count` or
    # `:bit_length`.
    BitsSize = Data.define(:which, :bits, :node) do
      def type = Types::USIZE
      def range = 0..bits.type.width
    end
    # `{}` of a Hash, `Set.new` of a Set (`type`).
    NewMap = Data.define(:type, :node)
    # `map.key?(key)`, `set.include?(key)`.
    MapHas = Data.define(:map, :key, :node) do
      def type = Types::BOOL
    end
    # `map[key] ||= value`: the value of `key` in the map, or else `value`,
    # which is set for it.
    MapCache = Data.define(:map, :key, :value, :node) do
      def type = map.type.value
    end
    # `struct.merge(name: value, ...)` of a struct of the C API: `values` are
    # `[name, value]`.
    With = Data.define(:base, :values, :node) do
      def type = base.type
    end
    # `string.bytesize`.
    ByteSize = Data.define(:string, :node) do
      def type = Types::USIZE
    end
    # `string.getbyte(index)`: a byte that must be there.
    GetByte = Data.define(:string, :index, :node) do
      def type = Types::INTS.fetch(:u8)
    end
    # `array << value` as a value: the array, after the value is added.
    PushValue = Data.define(:array, :value, :node) do
      def type = array.type
    end
    # `array.uniq`: a new array of the elements but those equal to one before.
    Uniq = Data.define(:array, :node) do
      def type = array.type
    end
    # `array.max` of integers: the largest element (of an array that is not
    # empty).
    ArrayMax = Data.define(:array, :node) do
      def type = array.type.elem
      def range = type.range
    end
    # `array.pop`: the last element, taken out of the array (that is not
    # empty).
    Pop = Data.define(:array, :node) do
      def type = array.type.elem
    end
    # `array.flatten` of tuples of integers of the same type: a new array of
    # their fields.
    Flatten = Data.define(:array, :type, :node)

    # `nil` of `type` (a `T?`).
    NilLit = Data.define(:type, :node)
    # A value of `T` as one of `T?` (`type`); `check`: whether an integer may be
    # the largest of its type, which is `nil` in C (asserted not to be).
    Some = Data.define(:value, :type, :check, :node)
    # Whether a value of `T?` is not `nil` (as a condition, or `!x.nil?`).
    Present = Data.define(:value, :node) do
      def type = Types::BOOL
    end
    # The value of a `T?` that is known not to be `nil` (narrowed), as a `T`.
    Unwrap = Data.define(:value, :node) do
      def type = value.type.inner
      def range = type.min..(type.max - 1)
    end
    # A value of a union whose class is known to be one of `records`
    # (narrowed by `case` or `is_a?`): a value of the union, whose fields are
    # read by `Variant` when it is one class.
    Narrowed = Data.define(:value, :records, :node) do
      def type = value.type
    end
    # The value of the class `record` of a value of a union (`value.as.x`).
    Variant = Data.define(:value, :record, :node) do
      def type = record
    end
    # A value of the class `record` (a Data) as a value of the union `union`,
    # where the union goes (`Goto.new(b)` of a `term`).
    ToUnion = Data.define(:value, :union, :record, :node) do
      def type = union
    end
    # `value.is_a?(record)` of a value of a union (or of `T?` of one).
    IsA = Data.define(:value, :record, :node) do
      def type = Types::BOOL
    end
    # The tag of a value of a union (or of `T?` of one), the subject of a
    # `case` on its classes.
    Tag = Data.define(:value, :node) do
      def union = value.type.is_a?(Types::Optional) ? value.type.inner : value.type
      def type = union.tag
    end

    # A block that is a C function of its own, which a function of the
    # runtime calls on the elements of an array (`compiler_runtime.h`):
    # `params` are the locals of the element of the type `elem` (as of
    # `Each`), `body` its value (a `SortKey`, or a condition of
    # `bsearch_index`), and `captures` the locals of the method that it
    # reads, which it is given with `self`.
    Block = Data.define(:params, :elem, :body, :captures, :node)
    # The key of `sort_by`: the integers compared in order (one, or those of
    # an array literal).
    SortKey = Data.define(:values, :node)

    # Places that an assignment writes.

    LocalTarget = Data.define(:local, :node) do
      def type = local.type
    end
    FieldTarget = Data.define(:field, :node) do
      def type = field.type
    end
    # `instance.name = value` of an attribute of `attr_accessor`.
    InstanceFieldTarget = Data.define(:instance, :field, :node) do
      def type = field.type
    end
    # `array[index] = value`.
    ElementTarget = Data.define(:array, :index, :node) do
      def type = array.type.elem
    end
    # A field of a tuple or a Struct in an array or an instance variable.
    MemberTarget = Data.define(:base, :field, :node) do
      def type = base.type.field_type(field)
    end

    # The C API.

    # A call of a function of the C API (`C.f(...)`, `Internal.f(...)`):
    # `function` is its `CApi::Signature`, `args` the values of its inputs, in
    # their order. With one result, it is a value of its type; with more, the
    # value of a multiple assignment (`CResults`).
    CCall = Data.define(:function, :args, :node) do
      def results = function.results
      def type = results.size == 1 ? results[0] : Types::VOID
      def range = type.range
      def fallible? = function.fallible?
    end
    # The struct that an object of the C API points to (`C.encoding_t(enc)`):
    # `type` is the struct.
    CStruct = Data.define(:object, :type, :node)
    # A field of a struct of the C API that is an array of a fixed length
    # (`char_name[:string]`): a new Array of all its elements.
    CArrayField = Data.define(:base, :field, :type, :node) do
      def length = base.type.field_type(field).length
    end
    # `string.byteslice(start, length)` as an argument of a function of the C
    # API: a view of the bytes of the String, not a copy (`start` and `length`
    # asserted to be in it).
    ByteView = Data.define(:string, :start, :length, :node) do
      def type = Types::STRING
    end
    # `e.code` of the error that `rescue Naraku::C::Error => e` rescues
    # (`value`, the local `e`), of the type `C::error_t`.
    ExceptionCode = Data.define(:value, :type, :node)

    # Statements.

    Assign = Data.define(:target, :value, :node)
    # `a, b = x, y`: the values are taken before the targets are written.
    MultiAssign = Data.define(:targets, :values, :node)
    Push = Data.define(:array, :value, :node)
    # `array.pop` whose value is not used: the last element is taken out.
    Drop = Data.define(:array, :node)
    # `target.clear` of an Array, a Hash or a Set of a local or an instance
    # variable (`target`, a `LocalRef` or a `FieldRef`): its items (or entries)
    # are put back into the arena, with the objects that its items have that
    # nothing else has (`Escapes#clear_contents`).
    Clear = Data.define(:target, :node)
    # `map[key] = value`.
    MapPut = Data.define(:map, :key, :value, :node)
    # `set << item`, `set.add(item)`.
    SetAdd = Data.define(:set, :item, :node)
    # `set.merge(array)`: each element of the array added.
    SetMerge = Data.define(:set, :array, :node)
    # `array.sort_by! { |x| key }`.
    SortInPlace = Data.define(:array, :block, :node)
    # A call whose value is not used.
    Perform = Data.define(:call, :node)
    # The call of a stage of the compilation (`call`, of a method of
    # `%a{stage}`), as a statement of the body of its caller: `target =
    # call` (`target` a `LocalTarget`), or the call alone of a stage of no
    # value (`target` nil). The stage runs in an arena of its own, and its
    # result is copied out of it (`Stages`).
    Stage = Data.define(:target, :call, :node)
    If = Data.define(:cond, :then_body, :else_body, :node)
    # `arms` are `[values, body]`.
    Case = Data.define(:subject, :arms, :else_body, :node)
    While = Data.define(:cond, :body, :node)
    Loop = Data.define(:body, :node)
    # `array.each { |x| }`, `each_with_index { |x, i| }`: `params` are the
    # locals of the element (one, or one per field of a tuple, nil for `_`),
    # `index` the local of the index (nil for a hidden one).
    Each = Data.define(:array, :params, :index, :body, :node)
    # `count.times { |i| }`.
    Times = Data.define(:count, :index, :body, :node)
    Break = Data.define(:node)
    Next = Data.define(:node)
    Return = Data.define(:value, :node)
    # `raise PatternError.new(code, offset, length)`.
    RaisePattern = Data.define(:code, :offset, :length, :node)
    # `raise C::Error.from_code(code)`: an error code of the C API.
    RaiseCError = Data.define(:code, :node)
    # Any other `raise`: a bug of Naraku.
    RaiseInternal = Data.define(:node)
    # The statement of the body of a method that ends with `rescue
    # Naraku::C::Error` (or `=> exception`) that calls a function of the C
    # API that returns an error code (`call`, a `CCall`): `x = call`, `a, b =
    # call`, the call alone, or the call as the value of the method. Its error
    # (but `NK_SUCCESS`) runs `handler`, the statements of the rescue, which
    # end the method.
    RescueCall = Data.define(:stmt, :call, :exception, :handler, :node)
    # `a, b = C.f(...)`: the results of a call of a function of the C API
    # (`call`, a `CCall`) assigned to locals (`targets`, a `LocalTarget` of
    # each, or nil for one that is not kept).
    CResults = Data.define(:call, :targets, :node)
    # `raise Unsupported` (or `raise Unsupported, 'message'`, the message
    # Ruby only) of an exception class (`exception`, a `Namespace`): its
    # error code returned.
    RaiseException = Data.define(:exception, :node)
    # The body of a method that ends with `rescue` of exception classes: the
    # call of the function of its statements before `rescue` (`call`), as
    # the value of the method (`target` `:result`) or alone (`target` nil),
    # and a `RescueClause` for each `rescue`, in their order. An error of
    # another code passes up.
    RescueClasses = Data.define(:target, :call, :clauses, :node)
    # A `rescue` of exception classes: `exceptions` (`Namespace`s), those
    # classes and their subclasses that no clause before it rescues, whose
    # errors run `handler`, its statements, which end the method.
    RescueClause = Data.define(:exceptions, :handler, :node)

    # Whether the arms of a `case` on `subject` (`[values, ...]`) have all its
    # values: all the symbols of an enum, all the enumerators of an enum of
    # the C API, or all the classes of a union that is not `nil`.
    def self.exhaustive?(subject, arms)
      count = arms.sum { it[0].size }
      type = subject.type
      if subject.is_a?(Tag)
        subject.value.type.is_a?(Types::Union) && count == subject.union.variants.size
      elsif type.is_a?(Types::Int)
        enumerators = type.enumerators or return false
        values = arms.flat_map { it[0] }.map { it.is_a?(ConstRef) ? it.const.value : it.value }
        values.uniq.size == values.size && values.sort == enumerators.values.uniq.sort
      else
        type.is_a?(Types::Enum) && count == type.symbols.size
      end
    end

    # The local of a value that is a local, as it is, narrowed or not
    # (`nil` for another value).
    def self.root_local(ir)
      case ir
      when LocalRef then ir.local
      when Unwrap, Narrowed then root_local(ir.value)
      end
    end

    # Visits the nodes under `node` (statements and expressions), the outer
    # ones first.
    def self.walk(node, &)
      case node
      when ::Array then node.each { walk(it, &) }
      when Data
        return unless node.class.name.start_with?('Kikyo::IR::')

        yield node
        node.to_h.each_value { walk(it, &) }
      end
    end
  end
end
