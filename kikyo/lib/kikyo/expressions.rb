# frozen_string_literal: true

require_relative 'c_api_checks'
require_relative 'ir'
require_relative 'operators'
require_relative 'types'

module Kikyo
  # The checks of the expressions of the subset for `Checker`: their types,
  # the ranges of the values of the integers, and the calls.
  module Expressions
    include Operators
    include CApiChecks

    INT_TESTS = { odd?: :odd, even?: :even, zero?: :zero, positive?: :positive, negative?: :negative }.freeze
    # The tests of the bits of an integer that is not negative by another:
    # whether they have a bit in common (`anybits?`), or none (`nobits?`).
    INT_BITS_TESTS = %i[anybits? nobits?].freeze
    QUANTIFIERS = { any?: :any, all?: :all, none?: :none }.freeze
    # The methods of the arrays whose blocks are C functions of their own,
    # which the functions of the runtime call (`Block`).
    BLOCK_FUNCTIONS = %i[sort_by sort_by! bsearch_index].freeze
    # The nodes that take `T?` from where they go (rather than `T`).
    OPTIONAL_NODES = [Prism::NilNode, Prism::IfNode, Prism::CaseNode, Prism::ParenthesesNode].freeze

    private

    # An expression whose type is `type` (converted if it is an integer).
    def value(node, type)
      # A value of `T?` but `nil` (or a branch that may be `nil`) is one of
      # `T`, which takes its type from `T`.
      expected = type.is_a?(Types::Optional) && OPTIONAL_NODES.none? { node.is_a?(it) } ? type.inner : type
      coerce(expression(node, expected), type, node)
    end

    # A condition: a `bool`, or a `T?`, true if it is not `nil`.
    def condition(node)
      ir = expression(node, Types::BOOL)
      return IR::Present.new(ir, node) if ir.type.is_a?(Types::Optional)

      coerce(ir, Types::BOOL, node)
    end

    def coerce(ir, type, node)
      from = ir.type
      if type.is_a?(Types::Int)
        return int_literal(ir.value, type, node) if from.is_a?(Types::Literal)
        raise error(node, "#{from} for #{type}") unless from.is_a?(Types::Int)
        return ir if from == type && type.include?(range_of(ir))

        cast = !type.include?(from.range)
        check = !type.include?(range_of(ir))
        return ir unless cast || check

        range = [range_of(ir).begin, type.min].max..[range_of(ir).end, type.max].min
        return IR::Convert.new(ir, type, range, cast, check, node)
      end
      return optional(ir, type, node) if type.is_a?(Types::Optional) && from != type
      return IR::ToUnion.new(ir, type, from, node) if type.is_a?(Types::Union) && type.variants.include?(from)
      raise error(node, "#{from} for #{type}") unless from == type

      ir
    end

    def int_literal(value, type, node)
      raise error(node, "#{value} is out of #{type}") unless type.include?(value..value)

      IR::IntLit.new(value, type, node)
    end

    def range_of(ir)
      return ir.range if ir.respond_to?(:range)

      ir.type.range
    end

    def expression(node, expected = nil)
      case node
      when Prism::IntegerNode
        return bits_literal(node, expected) if expected.is_a?(Types::Bits)

        expected.is_a?(Types::Int) ? int_literal(node.value, expected, node) : IR::IntLit.new(node.value, Types::Literal.new(node.value), node)
      when Prism::TrueNode, Prism::FalseNode then IR::BoolLit.new(node.is_a?(Prism::TrueNode), node)
      when Prism::SymbolNode then symbol(node, expected)
      when Prism::LocalVariableReadNode then local_read(lookup_local(node.name, node.depth, node), node)
      when Prism::ItLocalVariableReadNode then local_read(lookup_local(:it, 0, node), node)
      when Prism::NilNode
        raise error(node, "nil is of T? (not #{expected || 'unknown'})") unless expected.is_a?(Types::Optional)

        IR::NilLit.new(expected, node)
      when Prism::InstanceVariableReadNode then IR::FieldRef.new(field_of(node.name, node), node)
      when Prism::ConstantReadNode, Prism::ConstantPathNode then constant(node)
      when Prism::OrNode
        return bsearch_index(node.left, node.right, node) if node.left.is_a?(Prism::CallNode) && node.left.name == :bsearch_index

        # The right is read where the left is false.
        left = condition(node.left)
        IR::Logic.new(:or, left, narrowed(false_facts_of(left)) { condition(node.right) }, node)
      when Prism::AndNode
        # The right is read where the left is true.
        left = condition(node.left)
        IR::Logic.new(:and, left, narrowed(facts_of(left)) { condition(node.right) }, node)
      when Prism::ParenthesesNode
        stmts = statements_of(node.body)
        raise error(node, 'parentheses of the subset have an expression') unless stmts.size == 1

        expression(stmts[0], expected)
      when Prism::IfNode then choice(node, expected)
      when Prism::CaseNode then case_value(node, expected)
      when Prism::ArrayNode then array_literal(node, expected)
      when Prism::RangeNode then range_literal(node, expected)
      when Prism::HashNode, Prism::KeywordHashNode
        return struct_literal(node, expected) if expected.is_a?(Types::Record) && expected.extern
        raise error(node, "a hash literal needs its type from where it goes (#{expected || 'unknown'})") unless expected.is_a?(Types::Map)
        raise error(node, 'a hash literal of the subset is empty ({}); set the values') unless node.elements.empty?

        IR::NewMap.new(expected, node)
      when Prism::IndexOrWriteNode then map_cache(node)
      when Prism::StringNode
        raise error(node, "a string literal of the subset is '', a String of no bytes") unless node.unescaped.empty? && expected == Types::STRING

        IR::NewArray.new(Types::STRING, node)
      # The value of `name:` (a keyword of the same name as a local).
      when Prism::ImplicitNode then expression(node.value, expected)
      when Prism::CallNode then call(node, expected)
      else raise error(node, "an expression out of the subset: #{node.type}")
      end
    end

    # `map[key] ||= value`: the value of a Hash that it has or else sets. It
    # tells a value from none, not a false one: the values are not `bool`.
    def map_cache(node)
      raise error(node, '&. is out of the subset') if node.safe_navigation?

      map = expression(node.receiver)
      raise error(node, "||= of an index is of a Hash, not #{map.type}") unless map.type.is_a?(Types::Map)
      raise error(node, "||= of a Hash of #{map.type.value} (false is a value)") if map.type.value == Types::BOOL

      args = node.arguments&.arguments || []
      raise error(node, 'an index of the subset is one value') unless args.size == 1

      IR::MapCache.new(map, value(args[0], map.type.key), value(node.value, map.type.value), node)
    end

    def symbol(node, expected)
      raise error(node, "a symbol is a value of an enum (#{node.unescaped})") unless expected.is_a?(Types::Enum)

      symbol = node.unescaped.to_sym
      raise error(node, ":#{symbol} is not of #{expected}") unless expected.symbols.include?(symbol)

      IR::EnumLit.new(expected, symbol, node)
    end

    def constant_name(node)
      case node
      when Prism::ConstantReadNode then [node.name.to_s]
      when Prism::ConstantPathNode
        raise error(node, 'a constant of the subset is not of the top (::)') unless node.parent

        [*constant_name(node.parent), node.name.to_s]
      end
    end

    def constant(node)
      names = constant_name(node)
      const =
        begin
          @program.lookup(names, @ns, :constants)
        rescue CApi::Unsupported => e
          raise error(node, e.message)
        end
      raise error(node, "unknown constant #{names.join('::')}") unless const
      raise error(node, "#{names.join('::')} is Ruby only (@rbs skip)") if const.is_a?(Skipped)

      IR::ConstRef.new(const, node)
    end

    def choice(node, expected)
      raise error(node, 'an if of a value has else (and no elsif)') unless node.subsequent.is_a?(Prism::ElseNode)

      cond = condition(node.predicate)
      then_value = narrowed(facts_of(cond)) { single_value(node.statements, expected, node) }
      else_value = narrowed(false_facts_of(cond)) { single_value(node.subsequent.statements, expected || then_value.type, node) }
      type = expected || then_value.type
      # A conversion of a branch is of its expression (where the checks of
      # Ruby wrap it).
      then_node = node.statements.body.first
      else_node = node.subsequent.statements.body.first
      IR::Choice.new(cond, coerce(then_value, type, then_node), coerce(else_value, type, else_node), type, node)
    end

    def single_value(stmts_node, expected, owner)
      stmts = statements_of(stmts_node)
      raise error(owner, 'a branch of a value is one expression') unless stmts.size == 1

      # A branch of `T?` but `nil` (or another branch) is of `T`.
      expected = expected.inner if expected.is_a?(Types::Optional) && OPTIONAL_NODES.none? { stmts[0].is_a?(it) }
      expression(stmts[0], expected)
    end

    def case_value(node, expected)
      raise error(node, 'a case of a value needs its type from where it goes') unless expected

      subject, arms = case_arms(node) { coerce(single_value(it, expected, node), expected, node) }
      else_value = node.else_clause&.then { coerce(single_value(it.statements, expected, node), expected, node) }
      raise error(node, 'a case of a value without else has an arm for each symbol of its enum') if else_value.nil? && !exhaustive?(subject, arms)

      IR::CaseValue.new(subject, arms, else_value, expected, node)
    end

    def array_literal(node, expected)
      case expected
      when Types::Array
        return IR::NewArray.new(expected, node) if node.elements.empty?
        raise error(node, 'a splat is out of the subset') if node.elements.any?(Prism::SplatNode)

        IR::ArrayLiteral.new(expected, node.elements.map { value(it, expected.elem) }, node)
      when Types::Tuple
        raise error(node, 'a range of the C API is a Range of Ruby: first..last makes one') if expected == CApi::Mapping::RANGE
        raise error(node, "a tuple #{expected} has #{expected.fields.size} values") unless node.elements.size == expected.fields.size

        IR::Compose.new(expected, node.elements.zip(expected.types).map { |v, t| value(v, t) }, node)
      else raise error(node, "an array literal needs its type from where it goes (#{expected || 'unknown'})")
      end
    end

    # `first..last`, a range of the C API (`C::range`), which has both ends.
    def range_literal(node, expected)
      unless expected == CApi::Mapping::RANGE
        raise error(node, "a range literal of the subset is a range of the C API, C::range (not #{expected || 'unknown'})")
      end
      raise error(node, 'a range of the C API has its last: first..last (not first...last)') if node.exclude_end?
      raise error(node, 'a range of the C API has both ends: first..last') unless node.left && node.right

      IR::Compose.new(expected, [node.left, node.right].map { value(it, Types::INTS.fetch(:u32)) }, node)
    end

    # Calls.

    def call(node, expected)
      if node.block && !QUANTIFIERS.key?(node.name) && !BLOCK_FUNCTIONS.include?(node.name)
        raise error(node, "a block of #{node.name} out of the subset (blocks are of the statements of loops)")
      end
      raise error(node, '&. is out of the subset') if node.safe_navigation?

      name = node.name
      args = node.arguments&.arguments || []
      return self_call(node, args) if node.receiver.nil?
      return unary_not(node) if name == :!
      return min_max(node, args, expected) if %i[max min].include?(name) && node.receiver.is_a?(Prism::ArrayNode)
      return bits_bit(node, args, expected) if name == :<< && expected.is_a?(Types::Bits)
      return bits_count(node) if name == :count && binary_digits?(node.receiver)
      return c_api_call(c_api_of(node.receiver), node) if c_api_of(node.receiver)
      return constant_call(node, args, expected) if constant_receiver?(node.receiver)

      # `freeze` keeps the Ruby from changing a value that it shares; C does
      # not, and the value is the same.
      if name == :freeze
        raise error(node, 'freeze takes no arguments') unless args.empty?

        return expression(node.receiver, expected)
      end

      # The left of `+` of arrays is of the type of the sum (an array literal
      # takes it).
      receiver = expression(node.receiver, name == :+ && expected.is_a?(Types::Array) ? expected : nil)
      return negate(receiver, node) if name == :-@

      if name == :+ && receiver.type.is_a?(Types::Array)
        raise error(node, '+ takes one array') unless args.size == 1

        return IR::Concat.new(receiver, value(args[0], receiver.type), node)
      end
      return bits_call(receiver, name, args, node) if receiver.type.is_a?(Types::Bits)
      return between(receiver, args, node) if name == :between? && receiver.type.is_a?(Types::Int)

      if ARITH_OPS.include?(name)
        raise error(node, "#{name} takes one value") unless args.size == 1

        return arith(name, receiver, expression(args[0], operand_type(receiver)), node)
      end
      if BITWISE_OPS.include?(name)
        raise error(node, "#{name} takes one value") unless args.size == 1

        return bitwise(name, receiver, expression(args[0]), node)
      end
      return int_bits_test(name, receiver, args, node) if INT_BITS_TESTS.include?(name) && int_like?(receiver)

      if COMPARE_OPS.include?(name)
        raise error(node, "#{name} takes one value") unless args.size == 1

        return compare(name, receiver, expression(args[0], operand_type(receiver)), node)
      end

      receiver_call(receiver, name, args, node)
    end

    # Whether `ir` is an integer (of a type of integers, or a literal).
    def int_like?(ir) = ir.type.is_a?(Types::Int) || ir.type.is_a?(Types::Literal)

    # `x.anybits?(y)` and `x.nobits?(y)` of integers that are not negative:
    # `(x & y) != 0` and `(x & y) == 0`.
    def int_bits_test(name, receiver, args, node)
      raise error(node, "#{name} takes one value") unless args.size == 1

      bits = bitwise(:&, receiver, expression(args[0]), node)
      compare(name == :anybits? ? :!= : :==, bits, IR::IntLit.new(0, Types::Literal.new(0), node), node)
    end

    # Whether the receiver of a call is a module or a class (not the value
    # of a constant).
    def constant_receiver?(receiver)
      return false unless receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)

      !@program.lookup(constant_name(receiver), @ns, :constants)
    end

    # A method of a value (not of `self`, a constant or a class).
    def receiver_call(receiver, name, args, node)
      if name == :nil? && receiver.type.is_a?(Types::Optional)
        raise error(node, 'nil? takes no arguments') unless args.empty?

        return IR::Not.new(IR::Present.new(receiver, node), node)
      end
      if name == :is_a? && (union = union_of(receiver.type))
        raise error(node, 'is_a? takes a class') unless args.size == 1

        return IR::IsA.new(receiver, class_of(args[0], union), node)
      end
      # `dup` of a value that C copies (a tuple, or a Struct of values).
      return receiver if name == :dup && args.empty? && (receiver.type.is_a?(Types::Tuple) || receiver.type.is_a?(Types::Record))

      case receiver.type
      when Types::Array then array_call(receiver, name, args, node)
      when Types::Map, Types::Set then map_call(receiver, name, args, node)
      when Types::Opaque
        raise error(node, "an object of the C API (#{receiver.type}) has no methods: it is passed to the functions of the C " \
                          'API, and C.NAME_t(object) reads its struct')
      when Types::Instance then instance_call(receiver, name, args, node)
      when Types::Record
        if receiver.type.extern
          return c_field(receiver, args, node) if name == :[]
          return c_merge(receiver, args, node) if name == :merge

          raise error(node, "a struct of the C API (#{receiver.type.c}) is a Hash: struct[:name] reads a field, and " \
                            'struct.merge(name: value) makes another')
        end
        raise error(node, "#{receiver.type} has no member #{name}") unless args.empty? && receiver.type.fields.include?(name)

        IR::Member.new(receiver, name, node)
      when Types::Tuple
        # `first` and `last` of a tuple are its first and last values, as of
        # an Array.
        if args.empty? && %i[first last].include?(name)
          return IR::Member.new(receiver, name == :first ? receiver.type.fields.first : receiver.type.fields.last, node)
        end

        range_by_first_and_last(receiver.type, node)
        raise error(node, "a tuple is read by a literal index: #{name}") unless name == :[] && args.size == 1

        IR::Member.new(receiver, tuple_field(receiver.type, args[0]), node)
      when Types::Int, Types::Literal
        return bit_length(coerce_int(receiver, node), args, node) if name == :bit_length

        test = INT_TESTS[name] or raise error(node, "a method of an integer out of the subset: #{name}")
        raise error(node, "#{name} takes no arguments") unless args.empty?

        IR::IntTest.new(test, coerce_int(receiver, node), node)
      when Types::Str then string_call(receiver, name, args, node)
      when Types::Union then variant_field(receiver, name, args, node)
      when Types::C_ERROR
        raise error(node, "a method of Naraku::C::Error out of the subset: #{name}") unless name == :code && args.empty?

        IR::ExceptionCode.new(receiver, @program.c_api.error_type, node)
      else raise error(node, "a method of #{receiver.type} out of the subset: #{name}")
      end
    end

    # The methods of a String of bytes: `bytesize`, `empty?`, `getbyte` of a
    # byte that is there, and `b` (of a String of bytes, a copy).
    def string_call(string, name, args, node)
      case [name, args.size]
      in [:bytesize, 0] then IR::ByteSize.new(string, node)
      in [:empty?, 0] then IR::ArrayEmpty.new(string, node)
      in [:b, 0] then IR::DupArray.new(string, string.type, node)
      in [:getbyte, 1] then IR::GetByte.new(string, value(args[0], Types::USIZE), node)
      in [:byteslice, _]
        raise error(node, 'byteslice of the subset is an argument of bytes of a function of the C API (a view of them)')
      else raise error(node, "a method of a String out of the subset: #{name}")
      end
    end

    # The methods of a Hash or a Set that read it.
    def map_call(map, name, args, node)
      no_args = -> { raise error(node, "#{name} takes no arguments") unless args.empty? }
      case [name, map.type]
      in [:size | :length, _]
        no_args.call
        IR::ArraySize.new(map, node)
      in [:empty?, _]
        no_args.call
        IR::ArrayEmpty.new(map, node)
      in [:key?, Types::Map] | [:include?, Types::Set]
        raise error(node, "#{name} takes a value") unless args.size == 1

        IR::MapHas.new(map, value(args[0], map.type.key), node)
      else raise error(node, "a method of #{map.type} out of the subset: #{name}")
      end
    end

    # The positional arguments and the keywords (by their names) of a call.
    def split_keywords(args, node)
      return [args, {}] unless args.last.is_a?(Prism::KeywordHashNode)

      keywords = args.last.elements.to_h do |assoc|
        raise error(node, 'a keyword of the subset is name: value') unless assoc.is_a?(Prism::AssocNode) && assoc.key.is_a?(Prism::SymbolNode)

        [assoc.key.unescaped.to_sym, assoc.value]
      end
      [args[...-1], keywords]
    end

    # A method of an instance of a translated class: an attribute that it
    # reads (`attr_reader`), or one of its public methods.
    def instance_call(receiver, name, args, node)
      klass = receiver.type.klass
      field = klass.fields[name]
      if field&.reader
        raise error(node, "#{klass.name}##{name} takes no arguments") unless args.empty?

        return IR::InstanceField.new(receiver, field, node)
      end
      method = klass.methods[name]
      raise error(node, "unknown method #{klass.name}##{name}") unless method&.instance? && !method.private
      raise error(node, "#{klass.name}##{name} takes #{method.params.size} arguments") unless args.size == method.params.size

      IR::Call.new(method, receiver, args.zip(method.params).map { |arg, (_, type)| value(arg, type) }, node)
    end

    # The type that a symbol operand, or an array literal, takes from the
    # other operand.
    def operand_type(other) = other.type.is_a?(Types::Enum) || other.type.is_a?(Types::Array) ? other.type : nil

    def coerce_int(ir, node)
      ir.type.is_a?(Types::Literal) ? int_literal(ir.value, Types::I64, node) : ir
    end

    def unary_not(node)
      raise error(node, '! takes no arguments') if node.arguments

      IR::Not.new(condition(node.receiver), node)
    end

    def self_call(node, args)
      case node.name
      when :raise, :loop then raise error(node, "#{node.name} is a statement")
      end
      method = @ns.methods[node.name]
      raise error(node, "unknown method #{node.name}") unless method
      raise error(node, "#{node.name} is Ruby only (@rbs skip)") if method.is_a?(Skipped)
      raise error(node, "#{method} is called without its receiver from #{@method}") if @method.instance? != method.instance?

      IR::Call.new(method, nil, call_args(method, args, node), node)
    end

    def call_args(method, args, node)
      raise error(node, "#{method} takes #{method.params.size} arguments, not #{args.size}") unless args.size == method.params.size

      args.zip(method.params).map { |arg, (_, type)| value(arg, type) }
    end

    def constant_call(node, args, expected)
      names = constant_name(node.receiver)
      if names == %w[Array] && node.name == :new
        raise error(node, 'Array.new of the subset takes the size and a value') unless args.size == 2

        type = expected.is_a?(Types::Array) ? expected : nil
        fill = expression(args[1], type&.elem)
        type ||= Types::Array.new(fill.type)
        raise error(node, 'the elements of Array.new need their type') if fill.type.is_a?(Types::Literal) && !expected

        return IR::FilledArray.new(type, value(args[0], Types::USIZE), coerce(fill, type.elem, node), node)
      end
      if names == %w[Set] && node.name == :new
        raise error(node, "Set.new needs its type from where it goes (#{expected || 'unknown'})") unless expected.is_a?(Types::Set)
        raise error(node, 'Set.new of the subset takes no arguments; add the members') unless args.empty?

        return IR::NewMap.new(expected, node)
      end
      if node.name == :new && (record = @program.lookup(names, @ns, :records)).is_a?(Types::Record)
        raise error(node, "#{record} takes #{record.fields.size} values") unless args.size == record.fields.size

        return IR::Compose.new(record, args.zip(record.types).map { |v, t| value(v, t) }, node)
      end

      target = @program.lookup_namespace(names, @ns) or raise error(node, "unknown module #{names.join('::')}")
      return new_instance(target, args, node) if node.name == :new && target.class? && !target.skipped

      method = target.methods[node.name]
      raise error(node, "unknown method #{target.name}.#{node.name}") unless method
      raise error(node, "#{target.name}.#{node.name} is Ruby only (@rbs skip)") if method.is_a?(Skipped)
      raise error(node, "#{method} is an instance method") if method.instance?

      IR::Call.new(method, nil, call_args(method, args, node), node)
    end

    def array_call(array, name, args, node)
      elem = array.type.elem
      no_args = -> { raise error(node, "#{name} takes no arguments") unless args.empty? }
      case name
      when :size, :length
        no_args.call
        IR::ArraySize.new(array, node)
      when :empty?
        no_args.call
        IR::ArrayEmpty.new(array, node)
      when :first, :last
        no_args.call
        IR::Element.new(array, nil, name, node)
      when :[]
        return slice(array, args, node) if args.size == 2
        raise error(node, '[] of an array takes an index (or a start and a length)') unless args.size == 1

        IR::Element.new(array, value(args[0], Types::USIZE), :index, node)
      when :dup
        no_args.call
        IR::DupArray.new(array, array.type, node)
      when :pack
        # The bytes of an array of `u8` as a String (its copy, in C).
        unless elem == Types::INTS.fetch(:u8) && args.size == 1 && args[0].is_a?(Prism::StringNode) && args[0].unescaped == 'C*'
          raise error(node, "pack of the subset is pack('C*') of an array of u8")
        end

        IR::DupArray.new(array, Types::STRING, node)
      when :include?
        raise error(node, 'include? takes a value') unless args.size == 1
        # The elements are compared as the keys of a Hash are, by their
        # contents (`==` of C for the integers, the enums and the bools).
        raise error(node, "include? of an array of #{elem} (whose elements are not compared by their contents)") unless Types.hashable?(elem)

        IR::Contains.new(array, value(args[0], elem), node)
      when :any?, :all?, :none?
        return IR::Not.new(IR::ArrayEmpty.new(array, node), node) if name == :any? && args.empty? && node.block.nil?

        quantified(array, name, node)
      when :sort_by
        no_args.call
        IR::SortedCopy.new(array, sort_block(node, elem), node)
      when :sort_by! then raise error(node, 'sort_by! is a statement (its value is not used)')
      when :pop
        no_args.call
        IR::Pop.new(array, node)
      when :<<, :push
        raise error(node, "#{name} of the subset adds one value") unless args.size == 1

        IR::PushValue.new(array, value(args[0], elem), node)
      when :uniq
        no_args.call
        raise error(node, "uniq of an array of #{elem} (whose elements are not compared by their contents)") unless Types.hashable?(elem)

        IR::Uniq.new(array, node)
      when :sort
        no_args.call
        # Integers, or Arrays of integers and Strings, which Ruby compares by
        # their elements (or bytes) in order, the shorter first where one
        # begins the other.
        unless elem.is_a?(Types::Int) || elem.is_a?(Types::Str) || (elem.is_a?(Types::Array) && elem.elem.is_a?(Types::Int))
          raise error(node, "sort of an array of #{elem} (use sort_by)")
        end

        IR::SortedCopy.new(array, identity_key(elem, node), node)
      when :max
        no_args.call
        raise error(node, "max of an array of #{elem}") unless elem.is_a?(Types::Int)

        IR::ArrayMax.new(array, node)
      when :flatten
        no_args.call
        unless elem.is_a?(Types::Tuple) && elem != CApi::Mapping::RANGE && elem.types.uniq.size == 1 && elem.types[0].is_a?(Types::Int)
          raise error(node, "flatten of an array of #{elem} (of the subset, of tuples of integers of one type)")
        end

        IR::Flatten.new(array, Types::Array.new(elem.types[0]), node)
      when :bsearch_index
        raise error(node, 'bsearch_index gives nil if no element is found (nil is out of the subset): ' \
                          'write array.bsearch_index { ... } || default')
      else raise error(node, "a method of an array out of the subset: #{name}")
      end
    end

    # `-value` of an integer, in `i64`.
    def negate(operand, node)
      raise error(node, '-@ takes no arguments') if node.arguments
      return IR::IntLit.new(-operand.value, Types::Literal.new(-operand.value), node) if operand.type.is_a?(Types::Literal)
      raise error(node, "- of #{operand.type}") unless operand.type.is_a?(Types::Int)

      operand = coerce(operand, Types::I64, node)
      range = -range_of(operand).end..-range_of(operand).begin
      overflow = !Types::I64.include?(range)
      range = [range.begin, Types::I64.min].max..[range.end, Types::I64.max].min if overflow
      IR::Negate.new(operand, Types::I64, range, overflow, node)
    end

    def quantified(array, name, node)
      block = node.block
      raise error(node, "#{name} of the subset takes a block") unless block.is_a?(Prism::BlockNode)

      @scopes.push({})
      params = block_params(block)
      params = [:it] if params.empty?
      locals = element_locals(node, params, array.type.elem)
      stmts = statements_of(block.body)
      raise error(node, "the block of #{name} is one condition") unless stmts.size == 1

      IR::Quantified.new(QUANTIFIERS.fetch(name), array, locals, condition(stmts[0]), node)
    ensure
      @scopes.pop if block.is_a?(Prism::BlockNode)
    end

    # `x.bit_length` of an integer that is not negative, of its type: one
    # that may be (a difference) is asserted not to be, as a `u64`.
    def bit_length(operand, args, node)
      raise error(node, 'bit_length takes no arguments') unless args.empty?

      operand = coerce(operand, Types::INTS.fetch(:u64), node) if range_of(operand).begin.negative?
      IR::BitLength.new(operand, operand.type, 0..range_of(operand).end.bit_length, node)
    end

    def min_max(node, args, expected)
      elements = node.receiver.elements
      raise error(node, "[a, b].#{node.name} of the subset has two values") unless elements.size == 2 && args.empty?

      left = expression(elements[0], expected)
      right = expression(elements[1], operand_type(left) || (left.type.is_a?(Types::Int) ? left.type : expected))
      left = expression(elements[0], right.type) if left.type.is_a?(Types::Literal) && right.type.is_a?(Types::Int)
      type = common_type(left, right, node)
      lr = range_of(coerce(left, type, node))
      rr = range_of(coerce(right, type, node))
      range = node.name == :max ? [lr.begin, rr.begin].max..[lr.end, rr.end].max : [lr.begin, rr.begin].min..[lr.end, rr.end].min
      IR::MinMax.new(node.name, coerce(left, type, node), coerce(right, type, node), type, range, node)
    end

    # `Name.new(args)` of a translated class: its instance, made by its
    # `initialize`.
    def new_instance(klass, args, node)
      init = klass.methods[:initialize]
      init = nil unless init.is_a?(MethodDecl)
      params = init ? init.params : []
      raise error(node, "#{klass.name}.new takes #{params.size} arguments") unless args.size == params.size

      IR::NewInstance.new(Types::Instance.new(klass), init, args.zip(params).map { |arg, (_, type)| value(arg, type) }, node)
    end

    # `array[start, length]`: a copy of a part of the array.
    def slice(array, args, node)
      IR::Slice.new(array, value(args[0], Types::USIZE), value(args[1], Types::USIZE), node)
    end
  end
end
