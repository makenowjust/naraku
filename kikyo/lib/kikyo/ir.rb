# frozen_string_literal: true

require_relative 'types'

module Kikyo
  # The typed bodies of the methods. An integer expression also has `range`,
  # the values it may take.
  module IR
    Local = Struct.new(:name, :type, :c_name)

    Function = Data.define(:decl, :params, :body, :locals)

    IntLit = Data.define(:value, :type, :node) do
      def range = value..value
    end
    BoolLit = Data.define(:value, :node) do
      def type = Types::BOOL
    end
    EnumLit = Data.define(:type, :symbol, :node)
    ConstRef = Data.define(:const, :node) do
      def type = const.type
      def range = const.value..const.value
    end
    SelfRef = Data.define(:type, :node)
    LocalRef = Data.define(:local, :node) do
      def type = local.type
    end
    FieldRef = Data.define(:field, :node) do
      def type = field.type
    end
    # Expressions with a dedicated C lowering for receiver calls.
    module Builtin
      def self.define(*fields, &)
        Data.define(*fields, :type, :node, &).include(self)
      end
    end

    # An integer field assignment used as the index of a table.
    AssignedIndex = Data.define(:target, :value, :node) do
      def type = target.type
    end

    # An element that must be there.
    Element = Data.define(:array, :index, :which, :node) do
      include Builtin

      def type = array.type.elem
    end
    Lookup = Builtin.define(:array, :index)
    MapFetch = Builtin.define(:array, :index, :fallback)
    ArrayMutation = Builtin.define(:operation, :array, :args) do
      def grows? = operation != :clear
    end
    ArraySize = Builtin.define(:array)
    ArrayEmpty = Builtin.define(:array)
    InstanceField = Data.define(:instance, :field, :node) do
      def type = field.type
    end
    Member = Data.define(:base, :field, :node) do
      def type = base.type.field_type(field)
    end
    # `overflow` is whether the result may be out of `type`.
    Arith = Data.define(:op, :left, :right, :type, :range, :overflow, :node)
    # A divisor asserted not to be 0.
    Modulo = Data.define(:left, :right, :type, :range, :node)
    FloorDiv = Data.define(:left, :right, :type, :range, :node)
    Divisor = Data.define(:value, :type, :range, :node)
    Compare = Data.define(:op, :left, :right, :node) do
      def type = Types::BOOL
    end
    Logic = Data.define(:op, :left, :right, :node) do
      def type = Types::BOOL
    end
    Not = Data.define(:operand, :node) do
      def type = Types::BOOL
    end
    # `check` if the value may be out of the type.
    Convert = Data.define(:value, :type, :range, :cast, :check, :node)
    Choice = Data.define(:cond, :then_value, :else_value, :type, :node) do
      def range
        ranges = [then_value, else_value].map { it.respond_to?(:range) ? it.range : it.type.range }
        ranges.map(&:begin).min..ranges.map(&:end).max
      end
    end
    # `arms` are `[values, expression]`.
    CaseValue = Data.define(:subject, :arms, :else_value, :type, :node)

    def self.stable_read?(ir)
      case ir
      when IR::FieldRef, IR::LocalRef, IR::SelfRef, IR::ConstRef, IR::IntLit, IR::BoolLit, IR::EnumLit then true
      when IR::InstanceField then stable_read?(ir.instance)
      else false
      end
    end

    # `receiver` is nil for `self` of the caller.
    Call = Data.define(:callee, :receiver, :args, :node) do
      def foldable?
        callee.pure && !callee.literal.nil? && (!receiver || IR.stable_read?(receiver)) && args.all? { IR.stable_read?(it) }
      end

      def type = callee.return_type
      def range = type.range
    end
    NewArray = Data.define(:type, :capacity, :node)
    FilledArray = Data.define(:type, :size, :value, :node)
    # `type` is that of the array, or a String of an array of `u8`.
    DupArray = Data.define(:array, :type, :node)
    Compose = Data.define(:type, :values, :node)
    # The items of a field of a fixed array, in a struct of the C API.
    FixedArrayLiteral = Data.define(:type, :elements, :node)
    # An item of a field of a fixed array of a struct of the C API, read in place.
    FixedElement = Data.define(:base, :field, :index, :type, :node)
    MinMax = Data.define(:op, :left, :right, :type, :range, :node)
    BitLength = Data.define(:operand, :type, :range, :node)
    Complement = Builtin.define(:operand)
    IntBit = Builtin.define(:operand, :index) do
      def range = 0..1
    end
    IntTest = Builtin.define(:test, :operand)
    Contains = Builtin.define(:array, :value)
    Quantified = Data.define(:kind, :array, :params, :cond, :node) do
      def type = Types::BOOL
    end
    Negate = Data.define(:operand, :type, :range, :overflow, :node)
    Concat = Data.define(:left, :right, :node) do
      def type = Types.thawed(left.type)
    end
    SortedCopy = Data.define(:array, :block, :node) do
      def type = Types.thawed(array.type)
    end
    BsearchIndex = Data.define(:array, :block, :fallback, :range, :node) do
      def type = Types::USIZE
    end
    ArrayLiteral = Data.define(:type, :elements, :node)
    # The integers of an array literal that only `any?`, `all?` or `none?` reads, in a C array of the function.
    Items = Data.define(:type, :elements, :node)
    Slice = Data.define(:array, :start, :length, :operation, :node) do
      def remove? = operation == :remove_slice
      def type = Types.thawed(array.type)
    end
    NewInstance = Data.define(:type, :init, :args, :node)
    # `check` is whether a shift is asserted to be narrower than the type.
    Bitwise = Data.define(:op, :left, :right, :type, :range, :check, :node)
    BitsLit = Data.define(:value, :type, :node)
    BitsBit = Data.define(:index, :type, :node)
    BitsOp = Data.define(:op, :left, :right, :node) do
      def type = left.type
    end
    BitsTest = Data.define(:test, :left, :right, :node) do
      def type = Types::BOOL
    end
    BitsSize = Data.define(:which, :bits, :node) do
      def type = Types::USIZE
      def range = 0..bits.type.width
    end
    NewMap = Data.define(:type, :node, :pairs) do
      def initialize(type:, node:, pairs: []) = super
    end
    MapHas = Builtin.define(:map, :key)
    # `map[key] ||= value`.
    ArrayCache = Data.define(:array, :index, :value, :node) do
      def field? = array.type.is_a?(Types::Instance)

      def type
        return index.type.inner if field?

        elem = array.type.elem
        elem.is_a?(Types::Optional) ? elem.inner : elem
      end
    end
    MapCache = Data.define(:map, :key, :value, :node) do
      def type = map.type.is_a?(Types::Lookup) ? map.type.elem : map.type.value
    end
    # `struct.merge(name: value, ...)` of a struct of the C API.
    With = Data.define(:base, :values, :node) do
      def type = base.type
    end
    ByteSize = Builtin.define(:string)
    # A byte that must be there.
    GetByte = Builtin.define(:string, :index)
    Rotate = Builtin.define(:array, :count)
    PushValue = Builtin.define(:array, :value)
    Uniq = Data.define(:array, :node) do
      def type = Types.thawed(array.type)
    end
    ArrayMax = Builtin.define(:array) do
      def range = type.range
    end
    Pop = Builtin.define(:array)
    Flatten = Data.define(:array, :type, :node, :width)
    # `array.map { ... }`: `body` runs for each item of `array`, and `value` is the item of the result.
    MapArray = Data.define(:array, :params, :body, :value, :type, :node)
    # `Array.new(size) { |index| ... }`.
    BlockArray = Data.define(:size, :index, :body, :value, :type, :node, :sequence)
    # `array.freeze` of a new array.
    Freeze = Data.define(:array, :type, :node)

    NilLit = Data.define(:type, :node)
    # `check` is whether an integer may be the largest of its type, which is
    # `nil` in C.
    Some = Data.define(:value, :type, :check, :node)
    Present = Data.define(:value, :node) do
      def type = Types::BOOL
    end
    Unwrap = Data.define(:value, :node) do
      def type = value.type.inner
      def range = type.min..(type.max - 1)
    end
    class CheckedUnwrap < Unwrap; end
    Narrowed = Data.define(:value, :records, :node) do
      def type = value.type
    end
    Variant = Data.define(:value, :record, :node) do
      def type = record.is_a?(Types::ArrayTarget) ? record.array : record
    end
    ToUnion = Data.define(:value, :union, :record, :node) do
      def type = union
    end
    IsA = Data.define(:value, :record, :node) do
      def type = Types::BOOL
    end
    Tag = Data.define(:value, :node) do
      def union = value.type.is_a?(Types::Optional) ? value.type.inner : value.type
      def type = union.tag
    end

    # A block that is a C function of its own. `captures` are the locals of the
    # method that it reads.
    Block = Data.define(:params, :elem, :body, :captures, :node)
    SortKey = Data.define(:values, :node)

    LocalTarget = Data.define(:local, :node) do
      def type = local.type
    end
    FieldTarget = Data.define(:field, :node) do
      def type = field.type
    end
    InstanceFieldTarget = Data.define(:instance, :field, :node) do
      def type = field.type
    end
    ElementTarget = Data.define(:array, :index, :node) do
      def type = array.type.elem
    end
    MemberTarget = Data.define(:base, :field, :node) do
      def type = base.type.field_type(field)
    end

    # With more than one result, the value of a `CResults`.
    CCall = Data.define(:function, :args, :node) do
      def results = function.results
      def type = results.size == 1 ? results[0] : Types::VOID
      def range = type.range
      def fallible? = function.fallible?
    end
    CStruct = Data.define(:object, :type, :node)
    # A copy of the items of the field, or a view of those that a pointer points to.
    CArrayField = Data.define(:base, :field, :len_field, :type, :node) do
      def length = base.type.field_type(field).length
      def view? = base.type.field_type(field).is_a?(Types::PointerArray)
    end
    # A view of the bytes of the String, not a copy.
    ByteView = Data.define(:string, :start, :length, :node) do
      def type = Types::STRING
    end
    ExceptionCode = Data.define(:value, :type, :node)

    Assign = Data.define(:target, :value, :node)
    # The values are taken before the targets are written.
    SliceStore = Data.define(:array, :index, :length, :source, :node)
    SwapSlices = Data.define(:array, :first, :second, :length, :node)
    TupleStore = Data.define(:array, :index, :tuple, :node)
    MultiAssign = Data.define(:targets, :values, :node)
    Push = Data.define(:array, :value, :node)
    # `string << other`: the bytes of `other` at the end of `string`.
    Append = Data.define(:string, :value, :node)
    Drop = Data.define(:array, :node)
    # Puts the items back into the arena, with the objects that only they have.
    Clear = Data.define(:target, :node)
    IndexedWrite = Data.define(:array, :index, :value, :node)
    MapPut = Data.define(:map, :key, :value, :node)
    SetAdd = Data.define(:set, :item, :node)
    SetMerge = Data.define(:set, :array, :node)
    SortInPlace = Data.define(:array, :block, :node)
    Perform = Data.define(:call, :node)
    ArenaBoundary = Data.define(:target, :call, :node)
    If = Data.define(:cond, :then_body, :else_body, :node)
    Case = Data.define(:subject, :arms, :else_body, :node)
    While = Data.define(:cond, :body, :post_test, :node)
    Loop = Data.define(:body, :node)
    # `params` are one local, or one per field of a tuple, nil for `_`.
    Each = Data.define(:array, :params, :index, :body, :node)
    Times = Data.define(:count, :index, :body, :node, :sequence)
    Break = Data.define(:node)
    Next = Data.define(:node)
    Return = Data.define(:value, :node)
    RaisePattern = Data.define(:code, :offset, :length, :node)
    RaiseCError = Data.define(:code, :node)
    # Any other `raise`: an internal error.
    RaiseInternal = Data.define(:node)
    # A call of the C API in a method that ends with `rescue of the C error`.
    # Its error runs `handler`, which ends the method.
    RescueCall = Data.define(:stmt, :call, :exception, :handler, :node)
    # `targets` has nil for a result that is not kept.
    CResults = Data.define(:call, :targets, :node)
    RaiseException = Data.define(:exception, :node)
    # An error of a code that no clause rescues passes up.
    RescueClasses = Data.define(:target, :call, :clauses, :cleanup, :node)
    # `exceptions` are the classes that no clause before it rescues.
    RescueClause = Data.define(:exceptions, :handler, :node)

    # Whether the arms of a `case` on `subject` have all its values.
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

    def self.root_local(ir)
      case ir
      when LocalRef then ir.local
      when Unwrap, Narrowed then root_local(ir.value)
      end
    end

    # The nodes of a struct that a push builds in the slot of its array, as a
    # call could push to the array after the room is made.
    IN_PLACE = [IntLit, BoolLit, EnumLit, ConstRef, SelfRef, LocalRef, FieldRef, Element, ArraySize, ArrayEmpty, InstanceField,
                Member, Arith, Compare, Logic, Not, Convert, Choice, Compose, ToUnion, NilLit, Some, Unwrap,
                Narrowed].freeze

    # Reserve once for chained pushes when evaluating the items cannot
    # itself mutate the array. Each store still advances the visible length.
    def self.push_chain(push)
      return unless push.array.is_a?(PushValue) && push.array.type.elem.is_a?(Types::Int)

      items = []
      loop do
        walk(push.value) { |node| return unless IN_PLACE.include?(node.class) }
        items << push.value
        break unless push.array.is_a?(PushValue)

        push = push.array
      end
      [push.array, items.reverse]
    end

    def self.push_in_place?(push)
      return false unless push.value.is_a?(Compose)

      walk(push.value) { |node| return false unless IN_PLACE.include?(node.class) }
      true
    end

    ARRAY_ALLOCATIONS = [NewArray, FilledArray, ArrayLiteral, MapArray, BlockArray, Concat, SortedCopy,
                         Uniq, Flatten, Slice, DupArray].freeze

    # A C field can also supply a fresh array. Its arena requirements depend on the field.
    def self.fresh_array?(node) = node.is_a?(CArrayField) || ARRAY_ALLOCATIONS.any? { node.is_a?(it) }

    METHOD_ENDS = [Return, RaisePattern, RaiseCError, RaiseInternal, RaiseException].freeze

    JUMPS = [Break, Next, *METHOD_ENDS].freeze

    def self.ends_method?(body) = METHOD_ENDS.include?(body.last.class)

    def self.node?(value) = value.is_a?(Data) && value.class.name.start_with?('Kikyo::IR::')

    # An operand can be a single node, a statement list or nested pairs
    # (case arms, named fields). Ignore metadata such as types and locations.
    def self.each_child(node, &)
      values = node.is_a?(::Array) ? node : node.deconstruct
      values.each do |value|
        if value.is_a?(::Array)
          each_child(value, &)
        elsif node?(value)
          yield value
        end
      end
    end

    # Visits the outer nodes first.
    def self.walk(node, &)
      return unless node.is_a?(::Array) || node?(node)

      yield node unless node.is_a?(::Array)
      each_child(node) { walk(it, &) }
    end
  end
end
