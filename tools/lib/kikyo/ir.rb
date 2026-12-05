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
    ConstRef = Data.define(:const, :node) do
      def type = const.type
      def range = const.value..const.value
    end
    ErrorCodeRef = Data.define(:name, :node) do
      def type = Types::ERROR_CODE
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
      def range = [then_value, else_value].map(&:range).then { it.map(&:begin).min..it.map(&:end).max }
    end
    # `case subject when a then x ... else y end` as a value: `arms` are
    # `[values, expression]`.
    CaseValue = Data.define(:subject, :arms, :else_value, :type, :node)
    # A call of a translated method or of a function of the prelude
    # (`callee`); `receiver` is `self` of an instance method (nil for `self`
    # of the caller). The arguments of a function of the prelude are the
    # positional ones and then the keywords.
    Call = Data.define(:callee, :receiver, :args, :node) do
      def type = callee.return_type
      def range = type.range
    end
    NewArray = Data.define(:type, :node)
    # `Array.new(size, value)`.
    FilledArray = Data.define(:type, :size, :value, :node)
    DupArray = Data.define(:array, :node) do
      def type = array.type
    end
    # A tuple (`[a, b]`) or a Struct (`Name.new(a, b)`).
    Compose = Data.define(:type, :values, :node)
    # `[a, b].max`, `[a, b].min`.
    MinMax = Data.define(:op, :left, :right, :type, :range, :node)
    # `odd?`, `even?`, `zero?`, `positive?` of an integer.
    IntTest = Data.define(:test, :operand, :node) do
      def type = Types::BOOL
    end
    # `array.include?(value)`.
    Contains = Data.define(:array, :value, :node) do
      def type = Types::BOOL
    end
    # `array.any? { |x| cond }` (`kind` `:any`, `:all` or `:none`).
    Quantified = Data.define(:kind, :array, :param, :cond, :node) do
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
    # `record.with(name: value, ...)` of a Data: `values` are `[name,
    # value]`.
    With = Data.define(:base, :values, :node) do
      def type = base.type
    end
    # `e.error_code` of the error that `rescue Naraku::Error => e` rescues.
    ExceptionCode = Data.define(:exception, :node) do
      def type = Types::ERROR_CODE
    end
    # `string.bytesize`.
    ByteSize = Data.define(:string, :node) do
      def type = Types::USIZE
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
    # `array[index] = value`.
    ElementTarget = Data.define(:array, :index, :node) do
      def type = array.type.elem
    end
    # A field of a tuple or a Struct in an array or an instance variable.
    MemberTarget = Data.define(:base, :field, :node) do
      def type = base.type.field_type(field)
    end

    # Statements.

    Assign = Data.define(:target, :value, :node)
    # `a, b = x, y`: the values are taken before the targets are written.
    MultiAssign = Data.define(:targets, :values, :node)
    Push = Data.define(:array, :value, :node)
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
    # Any other `raise`: a bug of Naraku.
    RaiseInternal = Data.define(:node)
    # The call of a function of the prelude that raises `Naraku::Error` in a
    # method that ends with `rescue Naraku::Error => exception`: `target =
    # call`, the call alone (`target` nil), or the call as the value of the
    # method (`target` `:result`). An error of one of `codes` (the names of
    # `Naraku::ErrorCode`) runs `handler`, the statements of the rescue,
    # which end the method; another error passes up.
    Rescue = Data.define(:target, :call, :codes, :exception, :handler, :node)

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
