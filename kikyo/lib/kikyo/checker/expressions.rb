# frozen_string_literal: true

require 'prism'

module Kikyo
  class Checker
    module Expressions
      # The nodes that take `T?` from where they go; another node is checked as of `T`.
      OPTIONAL_NODES = [Prism::NilNode, Prism::IfNode, Prism::CaseNode, Prism::ParenthesesNode].freeze

      private

      def value(node, type)
        expected = type.is_a?(Types::Optional) && OPTIONAL_NODES.none? { node.is_a?(it) } ? type.inner : type
        if expected.is_a?(Types::Sequence) && (node.is_a?(Prism::IntegerNode) || node.is_a?(Prism::RangeNode))
          return coerce(sequence_literal(node, expected), type, node)
        end

        coerce(expression(node, expected), type, node)
      end

      def nil_field?(node)
        node.is_a?(Prism::InstanceVariableReadNode) && @method.instance? && @ns.nil_fields.include?(node.name.to_s.delete_prefix('@').to_sym)
      end

      def condition(node)
        return IR::BoolLit.new(false, node) if nil_field?(node)

        truth_test(expression(node, Types::BOOL), node)
      end

      def truth_test(ir, node)
        return IR::BoolLit.new(true, node) if ir.is_a?(IR::FieldRef) && ir.type.is_a?(Types::Int)
        return IR::Compare.new(:==, ir, IR::BoolLit.new(true, node), node) if ir.type.is_a?(Types::Optional) && ir.type.inner == Types::BOOL
        return IR::Present.new(ir, node) if ir.type.is_a?(Types::Optional)

        return IR::BoolLit.new(true, node) if ir.type.is_a?(Types::Instance) && (ir.is_a?(IR::FieldRef) || ir.is_a?(IR::LocalRef))

        coerce(ir, Types::BOOL, node)
      end

      # In @field && @field.reader == value the very next read is safe.
      # Do not carry this fact past a call, which could replace the field.
      def guarded_condition(left, node)
        previous = @guarded_read
        if left.is_a?(IR::Present) && left.value.is_a?(IR::FieldRef)
          first = node
          first = first.receiver while first.is_a?(Prism::CallNode) && first.receiver
          @guarded_read = first if first.is_a?(Prism::InstanceVariableReadNode) && first.name == left.value.node.name
        end
        condition(node)
      ensure
        @guarded_read = previous
      end

      def coerce(ir, type, node)
        from = ir.type
        return IR::CheckedUnwrap.new(ir, node) if ir.is_a?(IR::FieldRef) && type.is_a?(Types::Enum) && from.is_a?(Types::Optional) && type == from.inner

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

        if type.is_a?(Types::Union) && type.methods? && from.is_a?(Types::Array)
          targets = type.variants.grep(Types::ArrayTarget).select { it.array == from && !it.writer }
          raise error(node, "expected one array reader for #{from} in #{type}") unless targets.one?

          return IR::ToUnion.new(ir, type, targets.first, node)
        end
        return IR::ToUnion.new(ir, type, from, node) if type.is_a?(Types::Union) && type.variants.include?(from)
        raise error(node, "#{from} for #{type}") unless from == type || Types.thawed(from) == type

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
        when Prism::SuperNode, Prism::ForwardingSuperNode then super_call(node)
        when Prism::SelfNode
          raise error(node, 'self needs an instance') unless @method.instance?

          IR::SelfRef.new(Types::Instance.new(@ns), node)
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
        when Prism::InstanceVariableReadNode
          ref = IR::FieldRef.new(field_of(node.name, node), node)
          node.equal?(@guarded_read) || @guarded_tests&.include?(node) ? IR::Unwrap.new(ref, node) : ref
        when Prism::ConstantReadNode, Prism::ConstantPathNode then constant(node)
        when Prism::OrNode
          return bsearch_index(node.left, node.right, node) if node.left.is_a?(Prism::CallNode) && node.left.name == :bsearch_index

          if expected && expected != Types::BOOL && node.left.is_a?(Prism::LocalVariableReadNode)
            ref = expression(node.left)
            if ref.type.is_a?(Types::Optional) && ref.type.inner == expected
              return IR::Choice.new(IR::Present.new(ref, node), IR::Unwrap.new(ref, node), value(node.right, expected), expected, node)
            end
          end
          left = condition(node.left)
          IR::Logic.new(:or, left, narrowed(false_facts_of(left)) { condition(node.right) }, node)
        when Prism::AndNode
          return IR::BoolLit.new(false, node) if expected == Types::BOOL && nil_field?(node.left)

          left = condition(node.left)
          right = narrowed(facts_of(left)) { guarded_condition(left, node.right) }
          IR::Logic.new(:and, left, right, node)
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

          pairs = node.elements.map do |pair|
            raise error(pair, 'unsupported hash entry') unless pair.is_a?(Prism::AssocNode)

            [value(pair.key, expected.key), value(pair.value, expected.value)]
          end
          IR::NewMap.new(type: expected, node:, pairs:)
        when Prism::IndexOrWriteNode then map_cache(node)
        when Prism::StringNode
          raise error(node, 'expected String for a string literal') unless [nil, Types::STRING].include?(expected)
          return IR::NewArray.new(Types::STRING, nil, node) if node.unescaped.empty?

          bytes = node.unescaped.bytes.map { int_literal(it, Types::INTS.fetch(:u8), node) }
          IR::ArrayLiteral.new(Types::STRING, bytes, node)
        # The value of `name:` (a keyword of the same name as a local).
        when Prism::ImplicitNode then expression(node.value, expected)
        when Prism::CallNode then call(node, expected)
        else raise error(node, "an expression out of the subset: #{node.type}")
        end
      end

      # The values are not `bool`: `||=` tells a value from none, not a false one.
      def map_cache(node)
        raise error(node, '&. is out of the subset') if node.safe_navigation?

        map = expression(node.receiver)
        args = node.arguments&.arguments || []
        raise error(node, 'an index of the subset is one value') unless args.size == 1

        if map.type.is_a?(Types::Array)
          mutable(map, :[]=, node)
          elem = map.type.elem
          inner = elem.is_a?(Types::Optional) ? elem.inner : elem
          raise error(node, 'array ||= needs reference elements') unless Types.reference?(inner)

          return IR::ArrayCache.new(map, value(args.first, Types::USIZE), value(node.value, inner), node)
        end
        if map.type.is_a?(Types::Instance) && map.type.klass.kind == :reference_tuple
          field = indexed_field(map.type.klass, args, node)
          raise error(node, 'tuple ||= needs an optional reference field') unless field.type.is_a?(Types::Optional) && field.type.pointer?

          return IR::ArrayCache.new(map, field, value(node.value, field.type.inner), node)
        end
        if map.type.is_a?(Types::Lookup) && map.type.identity?
          elem = map.type.elem
          raise error(node, 'identity hash ||= requires non-null, non-boolean values') if elem == Types::BOOL || elem.is_a?(Types::Optional)

          return IR::MapCache.new(map, value(args.first, map.type.key), value(node.value, elem), node)
        end
        raise error(node, "||= of an index is of a Hash, not #{map.type}") unless map.type.is_a?(Types::Map)
        raise error(node, "||= of a Hash of #{map.type.value} (false is a value)") if map.type.value == Types::BOOL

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

      def constant(node, indexed: false)
        names = constant_name(node)
        const =
          begin
            @program.lookup(names, @method.owner, :constants)
          rescue CApi::Unsupported => e
            raise error(node, e.message)
          end
        raise error(node, "unknown constant #{names.join('::')}") unless const
        raise error(node, "#{names.join('::')} is Ruby only (@kikyo skip)") if const.is_a?(Program::Skipped)

        raise error(node, 'a constant array can only be indexed') if !indexed && const.is_a?(Program::Constant) && const.type.is_a?(Types::Array)

        raise error(node, 'a static hash can only be indexed') if !indexed && const.is_a?(Program::StaticTable) && const.key

        IR::ConstRef.new(const, node)
      end

      # An is_a? guard on a statically known local can discard a branch
      # whose result has a different representation.
      def static_integer_branch(node)
        test = node.predicate
        return unless test.is_a?(Prism::CallNode) && test.name == :is_a? && !test.block &&
                      test.receiver.is_a?(Prism::LocalVariableReadNode) && test.arguments&.arguments&.one? &&
                      constant_name(test.arguments.arguments.first) == %w[Integer]

        case expression(test.receiver).type
        when Types::Int then node.statements
        when Types::Sequence, Types::Array then node.subsequent.statements
        end
      end

      def choice(node, expected, cond = nil)
        raise error(node, 'an if of a value has else (and no elsif)') unless node.subsequent.is_a?(Prism::ElseNode)

        if (selected = static_integer_branch(node))
          return single_value(selected, expected, node)
        end

        cond ||= condition(node.predicate)
        then_value = narrowed(facts_of(cond)) { single_value(node.statements, expected, node) }
        else_value = narrowed(false_facts_of(cond)) { single_value(node.subsequent.statements, expected || then_value.type, node) }
        type = expected || then_value.type
        if type.is_a?(Types::Literal) && else_value.type.is_a?(Types::Literal)
          low, high = [then_value.value, else_value.value].minmax
          type = Types.int_for(low..high, Types::INTS.values_at(:u32, :i64, :u64))
          raise error(node, 'integer alternatives have no common type') unless type
        end
        # A conversion of a branch is of its expression, where the checks of Ruby wrap it.
        then_node = node.statements.body.first
        else_node = node.subsequent.statements.body.first
        IR::Choice.new(cond, coerce(then_value, type, then_node), coerce(else_value, type, else_node), type, node)
      end

      def single_value(stmts_node, expected, owner)
        stmts = statements_of(stmts_node)
        raise error(owner, 'a branch of a value is one expression') unless stmts.size == 1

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
          return IR::NewArray.new(expected, nil, node) if node.elements.empty?
          raise error(node, 'a splat is out of the subset') if node.elements.any?(Prism::SplatNode)

          IR::ArrayLiteral.new(expected, node.elements.map { value(it, expected.elem) }, node)
        when Types::Instance
          klass = expected.klass
          unless klass.kind == :reference_tuple && node.elements.size == klass.indexed_fields.size
            raise error(node, "invalid reference tuple literal for #{expected}")
          end

          args = node.elements.zip(klass.indexed_fields).map { |item, key| value(item, klass.fields.fetch(key).type) }
          IR::NewInstance.new(expected, nil, args, node)
        when Types::Tuple
          raise error(node, 'a range of the C API is a Range of Ruby: first..last makes one') if expected == @program.project.bindings.range
          raise error(node, "a tuple #{expected} has #{expected.fields.size} values") unless node.elements.size == expected.fields.size

          IR::Compose.new(expected, node.elements.zip(expected.types).map { |v, t| value(v, t) }, node)
        else raise error(node, "an array literal needs its type from where it goes (#{expected || 'unknown'})")
        end
      end

      def range_literal(node, expected)
        unless expected && expected == @program.project.bindings.range
          raise error(node, "a range literal of the subset is a range of the C API, C::range (not #{expected || 'unknown'})")
        end
        raise error(node, 'a range of the C API has its last: first..last (not first...last)') if node.exclude_end?
        raise error(node, 'a range of the C API has both ends: first..last') unless node.left && node.right

        IR::Compose.new(expected, [node.left, node.right].map { value(it, expected.types.first) }, node)
      end
    end
  end
end
