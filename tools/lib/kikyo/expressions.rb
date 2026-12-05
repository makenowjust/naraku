# frozen_string_literal: true

require_relative 'ir'
require_relative 'types'

module Kikyo
  # The checks of the expressions of the subset for `Checker`: their types,
  # the ranges of the values of the integers, and the calls.
  module Expressions
    ARITH_OPS = %i[+ - * / %].freeze
    COMPARE_OPS = %i[< <= > >= == !=].freeze
    INT_TESTS = { odd?: :odd, even?: :even, zero?: :zero, positive?: :positive }.freeze
    QUANTIFIERS = { any?: :any, all?: :all, none?: :none }.freeze
    # The methods of the arrays whose blocks are C functions of their own,
    # which the functions of the runtime call (`Block`).
    BLOCK_FUNCTIONS = %i[sort_by sort_by! bsearch_index].freeze

    private

    # An expression whose type is `type` (converted if it is an integer).
    def value(node, type)
      coerce(expression(node, type), type, node)
    end

    def condition(node) = value(node, Types::BOOL)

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
        expected.is_a?(Types::Int) ? int_literal(node.value, expected, node) : IR::IntLit.new(node.value, Types::Literal.new(node.value), node)
      when Prism::TrueNode, Prism::FalseNode then IR::BoolLit.new(node.is_a?(Prism::TrueNode), node)
      when Prism::SymbolNode then symbol(node, expected)
      when Prism::LocalVariableReadNode then IR::LocalRef.new(lookup_local(node.name, node.depth, node), node)
      when Prism::ItLocalVariableReadNode then IR::LocalRef.new(lookup_local(:it, 0, node), node)
      when Prism::InstanceVariableReadNode then IR::FieldRef.new(field_of(node.name, node), node)
      when Prism::ConstantReadNode, Prism::ConstantPathNode then constant(node)
      when Prism::OrNode
        return bsearch_index(node.left, node.right, node) if node.left.is_a?(Prism::CallNode) && node.left.name == :bsearch_index

        IR::Logic.new(:or, condition(node.left), condition(node.right), node)
      when Prism::AndNode then IR::Logic.new(:and, condition(node.left), condition(node.right), node)
      when Prism::ParenthesesNode
        stmts = statements_of(node.body)
        raise error(node, 'parentheses of the subset have an expression') unless stmts.size == 1

        expression(stmts[0], expected)
      when Prism::IfNode then choice(node, expected)
      when Prism::CaseNode then case_value(node, expected)
      when Prism::ArrayNode then array_literal(node, expected)
      when Prism::HashNode
        raise error(node, "a hash literal needs its type from where it goes (#{expected || 'unknown'})") unless expected.is_a?(Types::Map)
        raise error(node, 'a hash literal of the subset is empty ({}); set the values') unless node.elements.empty?

        IR::NewMap.new(expected, node)
      when Prism::IndexOrWriteNode then map_cache(node)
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
      return IR::ErrorCodeRef.new(names[1], node) if names.size == 2 && names[0] == 'ErrorCode'

      const = @program.lookup(names, @ns, :constants)
      raise error(node, "unknown constant #{names.join('::')}") unless const
      raise error(node, "#{names.join('::')} is Ruby only (@rbs skip)") if const.is_a?(Skipped)

      IR::ConstRef.new(const, node)
    end

    def choice(node, expected)
      raise error(node, 'an if of a value has else (and no elsif)') unless node.subsequent.is_a?(Prism::ElseNode)

      cond = condition(node.predicate)
      then_value = single_value(node.statements, expected, node)
      else_value = single_value(node.subsequent.statements, expected || then_value.type, node)
      type = expected || then_value.type
      IR::Choice.new(cond, coerce(then_value, type, node), coerce(else_value, type, node), type, node)
    end

    def single_value(stmts_node, expected, owner)
      stmts = statements_of(stmts_node)
      raise error(owner, 'a branch of a value is one expression') unless stmts.size == 1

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
        raise error(node, "a tuple #{expected} has #{expected.fields.size} values") unless node.elements.size == expected.fields.size

        IR::Compose.new(expected, node.elements.zip(expected.types).map { |v, t| value(v, t) }, node)
      else raise error(node, "an array literal needs its type from where it goes (#{expected || 'unknown'})")
      end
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
      return constant_call(node, args, expected) if node.receiver.is_a?(Prism::ConstantReadNode) || node.receiver.is_a?(Prism::ConstantPathNode)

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
      if ARITH_OPS.include?(name)
        raise error(node, "#{name} takes one value") unless args.size == 1

        return arith(name, receiver, expression(args[0], operand_type(receiver)), node)
      end
      if COMPARE_OPS.include?(name)
        raise error(node, "#{name} takes one value") unless args.size == 1

        return compare(name, receiver, expression(args[0], operand_type(receiver)), node)
      end

      receiver_call(receiver, name, args, node)
    end

    # A method of a value (not of `self`, a constant or a class).
    def receiver_call(receiver, name, args, node)
      case receiver.type
      when Types::Array then array_call(receiver, name, args, node)
      when Types::Map, Types::Set then map_call(receiver, name, args, node)
      when Types::Opaque then extern_call(receiver, name, args, node)
      when Types::Instance then instance_call(receiver, name, args, node)
      when Types::Record
        return record_with(receiver, args, node) if name == :with && receiver.type.extern

        raise error(node, "#{receiver.type} has no member #{name}") unless args.empty? && receiver.type.fields.include?(name)

        IR::Member.new(receiver, name, node)
      when Types::Tuple
        # `first` and `last` of a tuple are its first and last values, as of
        # an Array.
        if args.empty? && %i[first last].include?(name)
          return IR::Member.new(receiver, name == :first ? receiver.type.fields.first : receiver.type.fields.last, node)
        end
        raise error(node, "a tuple is read by a literal index: #{name}") unless name == :[] && args.size == 1

        IR::Member.new(receiver, tuple_field(receiver.type, args[0]), node)
      when Types::Int, Types::Literal
        test = INT_TESTS[name] or raise error(node, "a method of an integer out of the subset: #{name}")
        raise error(node, "#{name} takes no arguments") unless args.empty?

        IR::IntTest.new(test, coerce_int(receiver, node), node)
      when Types::Str
        raise error(node, "a method of a String out of the subset: #{name}") unless name == :bytesize && args.empty?

        IR::ByteSize.new(receiver, node)
      when Types::EXCEPTION
        raise error(node, "a method of Naraku::Error out of the subset: #{name}") unless name == :error_code && args.empty?

        IR::ExceptionCode.new(receiver, node)
      else raise error(node, "a method of #{receiver.type} out of the subset: #{name}")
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

    # A call of a function of the prelude on a value of C. The keywords are
    # given in the order of the declaration (that of the parameters of C), so
    # that the arguments of C are in the order of the Ruby.
    def extern_call(receiver, name, args, node)
      ns = @program.namespaces.fetch(receiver.type.name)
      method = ns.methods[name] or raise error(node, "unknown method #{ns.name}##{name} (of the prelude)")

      positional, keywords = split_keywords(args, node)
      count = method.params.size - method.keywords.size
      raise error(node, "#{ns.name}##{name} takes #{count} arguments, not #{positional.size}") unless positional.size == count
      unless keywords.keys == method.keywords
        raise error(node, "#{ns.name}##{name} takes the keywords #{method.keywords.map { "#{it}:" }.join(', ')} in this order")
      end

      values = [*positional, *keywords.values].zip(method.params).map { |arg, (_, type)| value(arg, type) }
      IR::Call.new(method, receiver, values, node)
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

    # `record.with(name: value, ...)` of a Data: another one, with the values
    # of the names.
    def record_with(record, args, node)
      positional, keywords = split_keywords(args, node)
      raise error(node, 'with takes the fields as keywords') unless positional.empty? && !keywords.empty?

      values = keywords.map do |field, arg|
        raise error(node, "#{record.type} has no member #{field}") unless record.type.fields.include?(field)

        [field, value(arg, record.type.field_type(field))]
      end
      IR::With.new(record, values, node)
    end

    # The type that a symbol operand takes from the other operand.
    def operand_type(other) = other.type.is_a?(Types::Enum) ? other.type : nil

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
      if node.name == :new && (record = @program.lookup(names, @ns, :records))
        raise error(node, "#{record} takes #{record.fields.size} values") unless args.size == record.fields.size

        return IR::Compose.new(record, args.zip(record.types).map { |v, t| value(v, t) }, node)
      end

      target = @program.lookup_namespace(names, @ns) or raise error(node, "unknown module #{names.join('::')}")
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
        raise error(node, '[] of an array takes an index') unless args.size == 1

        IR::Element.new(array, value(args[0], Types::USIZE), :index, node)
      when :dup
        no_args.call
        IR::DupArray.new(array, node)
      when :include?
        raise error(node, 'include? takes a value') unless args.size == 1
        raise error(node, "include? of an array of #{elem}") unless elem.is_a?(Types::Int) || elem.is_a?(Types::Enum) || elem == Types::BOOL

        IR::Contains.new(array, value(args[0], elem), node)
      when :any?, :all?, :none?
        return IR::Not.new(IR::ArrayEmpty.new(array, node), node) if name == :any? && args.empty? && node.block.nil?

        quantified(array, name, node)
      when :sort_by
        no_args.call
        IR::SortedCopy.new(array, sort_block(node, elem), node)
      when :sort_by! then raise error(node, 'sort_by! is a statement (its value is not used)')
      when :bsearch_index
        raise error(node, 'bsearch_index gives nil if no element is found (nil is out of the subset): ' \
                          'write array.bsearch_index { ... } || default')
      else raise error(node, "a method of an array out of the subset: #{name}")
      end
    end

    # The block of `sort_by` or `sort_by!` on the elements `elem`.
    def sort_block(node, elem)
      function_block(node, elem) do |stmt, ir|
        values = stmt.is_a?(Prism::ArrayNode) ? stmt.elements.map { sort_key_value(expression(it), it) } : [sort_key_value(ir || expression(stmt), node)]
        IR::SortKey.new(values, node)
      end
    end

    # A value of the key of `sort_by`: an integer, which Ruby compares as C
    # does (a key that is an array literal of integers compares them in
    # order, as Ruby compares arrays).
    def sort_key_value(ir, node)
      ir = coerce_int(ir, node)
      raise error(node, "a key of sort_by is an integer or an array literal of integers, not #{ir.type}") unless ir.type.is_a?(Types::Int)

      ir
    end

    # `array.bsearch_index { |x| cond } || fallback`: the index of the first
    # element for which `cond` is true (the elements for which it is false
    # being all before), or `fallback` if there is none.
    def bsearch_index(call_node, fallback_node, node)
      raise error(call_node, 'bsearch_index is of an array') unless call_node.receiver
      raise error(call_node, 'bsearch_index takes no arguments') if call_node.arguments
      raise error(call_node, '&. is out of the subset') if call_node.safe_navigation?

      array = expression(call_node.receiver)
      raise error(call_node, "bsearch_index of #{array.type}") unless array.type.is_a?(Types::Array)

      block = function_block(call_node, array.type.elem) { |stmt, ir| coerce(ir || expression(stmt, Types::BOOL), Types::BOOL, call_node) }
      IR::BsearchIndex.new(array, block, value(fallback_node, Types::USIZE), Types::USIZE.range, node)
    end

    # The block of a method of `BLOCK_FUNCTIONS` on the elements `elem`,
    # which is a C function of its own: a literal block of one expression, or
    # `&:name` (`{ it.name }`). The block gives its value from the statement
    # of the literal block (with `nil`), or from `nil` and the value of
    # `&:name`. The locals of the method that it reads are its captures.
    def function_block(node, elem)
      block = node.block
      start = @locals.size
      @scopes.push({})
      case block
      when Prism::BlockArgumentNode
        raise error(node, "the block of #{node.name} is a literal block or &:name") unless block.expression.is_a?(Prism::SymbolNode)

        param = declare_param(:it, elem)
        params = [param]
        body = yield nil, receiver_call(IR::LocalRef.new(param, block), block.expression.unescaped.to_sym, [], block)
      when Prism::BlockNode
        params = element_locals(node, block_params(block), elem)
        stmts = statements_of(block.body)
        raise error(node, "the block of #{node.name} is one expression") unless stmts.size == 1

        body = yield stmts[0], nil
      else raise error(node, "#{node.name} takes a block")
      end
      IR::Block.new(params, elem, body, captures(body, @locals[start..]), block)
    ensure
      @scopes.pop
    end

    # The locals that `body` reads but those of `internal` (declared in it).
    def captures(body, internal)
      found = []
      IR.walk(body) do |ir|
        next unless ir.is_a?(IR::LocalRef)
        next if internal.any? { it.equal?(ir.local) } || found.any? { it.equal?(ir.local) }

        found << ir.local
      end
      found
    end

    # The locals of the element `elem` of a block with the parameters
    # `params` (`block_params`): one, or one per value of a tuple (`nil` for
    # `_`).
    def element_locals(node, params, elem)
      params = params.first if params.size == 1 && params.first.is_a?(::Array)
      return [params.first && declare_param(params.first, elem)] unless params.size > 1

      raise error(node, "the element #{elem} is not a tuple of #{params.size}") unless elem.is_a?(Types::Tuple) && elem.fields.size == params.size

      params.zip(elem.types).map { |name, type| name && declare_param(name, type) }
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
      raise error(node, "the block of #{name} takes one parameter") unless params.size <= 1 && !params.first.is_a?(::Array)

      param = declare_param(params.first || :it, array.type.elem)
      stmts = statements_of(block.body)
      raise error(node, "the block of #{name} is one condition") unless stmts.size == 1

      IR::Quantified.new(QUANTIFIERS.fetch(name), array, param, condition(stmts[0]), node)
    ensure
      @scopes.pop if block.is_a?(Prism::BlockNode)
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

    # Arithmetic. The operands are of a type that has both; the result is of
    # that type if it has all the values the result may take, of `i64` if
    # the operands are of 32 bits or less (where the result is exact),
    # and otherwise of that type, `overflow` (asserted in C, and checked in
    # Ruby).
    def arith(op, left, right, node)
      left = expression_literal(left, right)
      right = expression_literal(right, left)
      [left, right].each do |operand|
        raise error(node, "#{op} of #{operand.type}") unless operand.type.is_a?(Types::Int) || operand.type.is_a?(Types::Literal)
      end
      if left.type.is_a?(Types::Literal) && right.type.is_a?(Types::Literal)
        value = left.value.public_send(op, right.value)
        return IR::IntLit.new(value, Types::Literal.new(value), node)
      end

      lr = range_of(left)
      rr = range_of(right)
      if %i[/ %].include?(op) && (lr.begin.negative? || rr.begin <= 0)
        raise error(node, "#{op} of the subset is of a value that is not negative by one that is positive")
      end

      range =
        case op
        when :+ then (lr.begin + rr.begin)..(lr.end + rr.end)
        when :- then (lr.begin - rr.end)..(lr.end - rr.begin)
        when :* then [lr.begin * rr.begin, lr.begin * rr.end, lr.end * rr.begin, lr.end * rr.end].minmax.then { it[0]..it[1] }
        when :/ then (lr.begin / rr.end)..(lr.end / rr.begin)
        when :% then 0..(rr.end - 1)
        end
      type = common_type(left, right, node)
      if type.include?(range)
        IR::Arith.new(op, left, right, type, range, false, node)
      elsif !type.wide? && Types::I64.include?(range)
        IR::Arith.new(op, left, right, Types::I64, range, false, node)
      else
        # The C asserts that the operands do not overflow, which is simple
        # but of a product of signed integers.
        raise error(node, "* of #{type} that may overflow is out of the subset") if op == :* && type.signed?

        clamped = [range.begin, type.min].max..[range.end, type.max].min
        IR::Arith.new(op, left, right, type, clamped, true, node)
      end
    end

    # A literal operand takes the type of the other operand.
    def expression_literal(ir, other)
      return ir unless ir.type.is_a?(Types::Literal) && other.type.is_a?(Types::Int)

      IR::IntLit.new(ir.value, other.type, ir.node)
    end

    # The type of two integer operands: one that has the values of both.
    def common_type(left, right, node)
      types = [left.type, right.type].grep(Types::Int)
      return types[0] if types.size == 1
      return left.type if types.empty? # both literal (a constant)
      return left.type if left.type == right.type

      a, b = types
      return a if a.include?(b.range)
      return b if b.include?(a.range)
      return Types::I64 if !a.wide? && !b.wide?

      raise error(node, "#{a} and #{b} have no common type")
    end

    def compare(op, left, right, node)
      left = expression_literal(left, right)
      right = expression_literal(right, left)
      lt = left.type
      rt = right.type
      if lt.is_a?(Types::Int) || rt.is_a?(Types::Int)
        raise error(node, "#{op} of #{lt} and #{rt}") unless [lt, rt].all?(Types::Int)

        comparable!(left, right, node)
      elsif %i[== !=].include?(op)
        # Two arrays are equal if their elements are, as the keys of a Hash
        # are compared.
        comparable = lt.is_a?(Types::Enum) || lt == Types::BOOL || (lt.is_a?(Types::Array) && Types.hashable?(lt))
        raise error(node, "#{op} of #{lt} and #{rt}") unless lt == rt && comparable
      else
        raise error(node, "#{op} of #{lt} and #{rt}")
      end
      IR::Compare.new(op, left, right, node)
    end

    # Two integers are compared in C as they are, or with the casts that
    # `CEmitter#compare_casts` makes; a signed value that may be negative is
    # not compared with an unsigned one of 64 bits.
    def comparable!(left, right, node)
      signed, unsigned = [left, right].partition { it.type.signed? }
      return if signed.empty? || unsigned.empty?
      return unless range_of(signed[0]).begin.negative? && unsigned[0].type.wide?

      raise error(node, "#{signed[0].type} that may be negative is compared with #{unsigned[0].type}")
    end
  end
end
