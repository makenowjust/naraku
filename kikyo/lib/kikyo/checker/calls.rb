# frozen_string_literal: true

module Kikyo
  class Checker
    module Calls
      INT_BITS_TESTS = %i[anybits? nobits?].freeze
      QUANTIFIERS = { any?: :any, all?: :all, none?: :none }.freeze
      BLOCK_FUNCTIONS = %i[sort_by sort_by! bsearch_index].freeze

      private

      def check_call_shape(node)
        if node.block && !QUANTIFIERS.key?(node.name) && !BLOCK_FUNCTIONS.include?(node.name) && node.name != :map && !array_new?(node)
          raise error(node, "a block of #{node.name} out of the subset (blocks are of the statements of loops)")
        end
        raise error(node, '&. is out of the subset') if node.safe_navigation?
      end

      def identity_literal(node, expected)
        unless expected.is_a?(Types::Lookup) && expected.identity? && node.receiver.elements.empty? && !node.arguments
          raise error(node, '{}.compare_by_identity needs an identity hash type')
        end

        IR::NewMap.new(type: expected, node:)
      end

      def collection_call(node, name, args, expected)
        if name == :to_a && args.empty? && node.receiver.is_a?(Prism::CallNode) && node.receiver.name == :each_slice
          each = node.receiver
          flat = each.receiver
          width = each.arguments&.arguments
          if !each.block && width&.one? && width.first.is_a?(Prism::IntegerNode) && width.first.value.positive? &&
             flat.is_a?(Prism::CallNode) && flat.name == :flatten && flat.receiver && !flat.arguments && !flat.block
            array = expression(flat.receiver)
            if array.type.is_a?(Types::Array) && array.type.elem.is_a?(Types::Array) && array.type.elem.elem.is_a?(Types::Int)
              return IR::Flatten.new(array, Types.thawed(array.type), node, width.first.value)
            end
          end
        end
        if name == :* && node.receiver.is_a?(Prism::ArrayNode) && node.receiver.elements.one? && args.one?
          item = node.receiver.elements.first
          if expected.is_a?(Types::Lookup) && expected.handler_table? && item.is_a?(Prism::NilNode)
            return IR::NewArray.new(expected, value(args.first, Types::USIZE), node)
          end
          return IR::FilledArray.new(Types.thawed(expected), value(args.first, Types::USIZE), value(item, expected.elem), node) if expected.is_a?(Types::Array)
        end
        if name == :map && node.receiver.is_a?(Prism::ArrayNode) && node.receiver.elements.all?(Prism::IntegerNode)
          return map_array(value(node.receiver, Types::Array.new(Types::I64)), args, node, expected)
        end
        return sequence_literal(node, expected) if name == :step && expected.is_a?(Types::Sequence)
        return identity_literal(node, expected) if name == :compare_by_identity && node.receiver.is_a?(Prism::HashNode)

        if name == :map
          # (0...n).map has the same size and block parameter as Array.new(n).
          sequence = integer_sequence(node) { |size| return block_array([size], node, expected) }
          return block_array(args, node, expected, sequence) if sequence
        end
        return bound_method(node, args, expected) if name == :method && expected.is_a?(Types::Union) && expected.methods?

        nil
      end

      def call(node, expected)
        check_call_shape(node)
        name = node.name
        args = node.arguments&.arguments || []
        special = collection_call(node, name, args, expected)
        return special if special
        return self_call(node, args, expected) if node.receiver.nil?
        return unary_not(node) if name == :!
        return min_max(node, args, expected) if %i[max min].include?(name) && node.receiver.is_a?(Prism::ArrayNode)
        return quantified(items(node.receiver), name, node) if QUANTIFIERS.key?(name) && node.receiver.is_a?(Prism::ArrayNode)
        if QUANTIFIERS.key?(name) && (sequence = integer_sequence(node))
          return quantified(compose_sequence(sequence, @program.sequence_type, node.receiver), name, node)
        end
        return bits_bit(node, args, expected) if name == :<< && expected.is_a?(Types::Bits)
        return bits_count(node) if name == :count && binary_digits?(node.receiver)
        return c_api_call(c_api_of(node.receiver), node) if c_api_of(node.receiver)
        return constant_call(node, args, expected) if constant_receiver?(node.receiver)

        if name == :freeze
          raise error(node, 'freeze takes no arguments') unless args.empty?

          return freeze(node, expected)
        end

        # An array literal on the left of `+` takes the type of the sum.
        receiver =
          if name == :[] && args.one? && constant_name(node.receiver)
            constant(node.receiver, indexed: true)
          else
            expression(node.receiver, name == :+ && expected.is_a?(Types::Array) ? Types.thawed(expected) : nil)
          end
        if receiver.is_a?(IR::ConstRef) && receiver.const.is_a?(Program::StaticTable) && receiver.const.key
          return IR::Element.new(receiver, value(args.first, receiver.const.key), :index, node)
        end

        receiver = checked_array(receiver, node) if name == :[]
        host = host_call(receiver, node)
        return host if host
        return negate(receiver, node) if name == :-@
        return map_array(receiver, args, node, expected) if name == :map && receiver.type.is_a?(Types::Array)

        if (signature = Builtins.lookup(receiver.type, name))
          return builtin_call(signature, receiver, args, node)
        end
        return bits_call(receiver, name, args, node) if receiver.type.is_a?(Types::Bits)
        return between(receiver, args, node) if name == :between? && receiver.type.is_a?(Types::Int)

        if Operators::ARITH_OPS.include?(name)
          raise error(node, "#{name} takes one value") unless args.size == 1

          return arith(name, receiver, expression(args[0], operand_type(receiver)), node)
        end
        if Operators::BITWISE_OPS.include?(name) || (name == :<< && int_like?(receiver))
          raise error(node, "#{name} takes one value") unless args.size == 1

          return bitwise(name, receiver, expression(args[0]), node)
        end
        return int_bits_test(name, receiver, args, node) if INT_BITS_TESTS.include?(name) && int_like?(receiver)

        return comparison_call(name, receiver, args, node) if Operators::COMPARE_OPS.include?(name)

        receiver_call(receiver, name, args, node)
      end

      def comparison_call(name, receiver, args, node)
        raise error(node, "#{name} takes one value") unless args.size == 1

        if %i[== !=].include?(name) && receiver.is_a?(IR::FieldRef) && receiver.type.is_a?(Types::Enum) &&
           args.first.is_a?(Prism::SymbolNode) && !receiver.type.symbols.include?(args.first.unescaped.to_sym)
          return IR::BoolLit.new(name == :!=, node)
        end

        compare(name, receiver, expression(args[0], operand_type(receiver)), node)
      end

      def int_like?(ir) = ir.type.is_a?(Types::Int) || ir.type.is_a?(Types::Literal)

      def int_bits_test(name, receiver, args, node)
        raise error(node, "#{name} takes one value") unless args.size == 1

        bits = bitwise(:&, receiver, expression(args[0]), node)
        compare(name == :anybits? ? :!= : :==, bits, IR::IntLit.new(0, Types::Literal.new(0), node), node)
      end

      def constant_receiver?(receiver)
        return false unless receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)

        !@program.lookup(constant_name(receiver), @method.owner, :constants)
      end

      def receiver_call(receiver, name, args, node)
        if name == :nil? && receiver.type.is_a?(Types::Optional)
          raise error(node, 'nil? takes no arguments') unless args.empty?

          return IR::Not.new(IR::Present.new(receiver, node), node)
        end
        if name == :is_a? && (union = union_of(receiver.type))
          raise error(node, 'is_a? takes a class') unless args.size == 1

          return IR::IsA.new(receiver, class_of(args[0], union), node)
        end
        # `dup` of a value that C copies.
        return receiver if name == :dup && args.empty? && (receiver.type.is_a?(Types::Tuple) || receiver.type.is_a?(Types::Record))

        case receiver.type
        when Types::Array then array_call(receiver, name, args, node)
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
          if args.empty? && %i[first last].include?(name)
            return IR::Member.new(receiver, name == :first ? receiver.type.fields.first : receiver.type.fields.last, node)
          end

          range_by_first_and_last(receiver.type, node)
          raise error(node, "a tuple is read by a literal index: #{name}") unless name == :[] && args.size == 1

          IR::Member.new(receiver, tuple_field(receiver.type, args[0]), node)
        when Types::Int, Types::Literal
          return bit_length(coerce_int(receiver, node), args, node) if name == :bit_length

          raise error(node, "a method of an integer out of the subset: #{name}")
        when Types::Str then string_call(name, node)
        when Types::Union
          return dispatch_call(receiver, name, args, node) if receiver.type.instances?

          if receiver.type.methods?
            raise error(node, 'a bound method supports call or []') unless %i[call []].include?(name)

            if name == :call && receiver.type.variants.grep(Types::ArrayTarget).any? { !it.writer }
              raise error(node, 'an array and method union only supports []')
            end

            return dispatch_call(receiver, :call, args, node)
          end

          variant_field(receiver, name, args, node)
        when @program.project.bindings.error
          raise error(node, "a method of #{@program.project.bindings.error&.name} out of the subset: #{name}") unless name == :code && args.empty?

          IR::ExceptionCode.new(receiver, @program.c_api.error_type, node)
        else raise error(node, "a method of #{receiver.type} out of the subset: #{name}")
        end
      end

      def string_call(name, node)
        case name
        when :<< then raise error(node, '<< of a String of the subset is a statement')
        when :byteslice
          raise error(node, 'byteslice of the subset is an argument of bytes of a function of the C API (a view of them)')
        else raise error(node, "a method of a String out of the subset: #{name}")
        end
      end

      def split_keywords(args, node)
        return [args, {}] unless args.last.is_a?(Prism::KeywordHashNode)

        keywords = args.last.elements.to_h do |assoc|
          raise error(node, 'a keyword of the subset is name: value') unless assoc.is_a?(Prism::AssocNode) && assoc.key.is_a?(Prism::SymbolNode)

          [assoc.key.unescaped.to_sym, assoc.value]
        end
        [args[...-1], keywords]
      end

      def instance_call(receiver, name, args, node)
        klass = receiver.type.klass
        return IR::InstanceField.new(receiver, indexed_field(klass, args, node), node) if name == :[] && klass.indexed_fields

        field = klass.fields[name]
        if field&.reader
          raise error(node, "#{klass.name}##{name} takes no arguments") unless args.empty?

          return IR::InstanceField.new(receiver, field, node)
        end
        method = klass.methods[name]
        raise error(node, "#{klass.name}##{name} is Ruby only (@kikyo skip)") if method.is_a?(Program::Skipped)
        raise error(node, "unknown method #{klass.name}##{name}") unless method&.instance? && !method.private

        method = with_defaults(method, args.size)
        raise error(node, "#{klass.name}##{name} takes #{method.params.size} arguments") unless args.size == method.params.size

        values = args.zip(method.params).map do |arg, (_, type)|
          next yield(type, arg) if block_given?

          name == :[] && args.one? ? index_value(arg, type) : value(arg, type)
        end
        IR::Call.new(method, receiver, values, node)
      end

      # The type that a symbol operand, or an array literal, takes from the other operand.
      def operand_type(other)
        type = other.type
        return type.inner if type.is_a?(Types::Optional) && type.inner.is_a?(Types::Enum)

        type if type.is_a?(Types::Enum) || type.is_a?(Types::Array)
      end

      def coerce_int(ir, node)
        ir.type.is_a?(Types::Literal) ? int_literal(ir.value, Types::I64, node) : ir
      end

      def unary_not(node)
        raise error(node, '! takes no arguments') if node.arguments

        IR::Not.new(condition(node.receiver), node)
      end

      def super_call(node)
        raise error(node, 'super with a block is outside the subset') if node.block

        parent = @method.owner.superclass
        target = parent&.methods&.[](@method.name)
        raise error(node, "no translated super method for #{@method}") unless @method.instance? && target.is_a?(Program::MethodDecl) && target.instance?

        raise error(node, 'super cannot call an external method with a different receiver layout') if target.external

        callee = @super_methods[[@ns, target]] ||= begin
          copy = target.specialize(@ns, ancestor: true)
          @pending_methods << copy
          copy
        end
        args =
          if node.is_a?(Prism::ForwardingSuperNode)
            raise error(node, "super forwards #{@params.size} arguments to #{target}") unless @params.size == target.params.size

            @params.zip(target.params).map { |local, (_, type)| coerce(local_read(local, node), type, node) }
          else
            supplied = node.arguments&.arguments || []
            callee = with_defaults(callee, supplied.size)
            call_args(callee, supplied, node)
          end
        IR::Call.new(callee, nil, args, node)
      end

      def self_call(node, args, expected)
        case node.name
        when :raise, :loop then raise error(node, "#{node.name} is a statement")
        end
        method = @ns.methods[node.name]
        raise error(node, "unknown method #{node.name}") unless method
        raise error(node, "#{node.name} is Ruby only (@kikyo skip)") if method.is_a?(Program::Skipped)
        return c_function_call(method, args, node, expected) if method.is_a?(Program::CFunctionMethod)
        raise error(node, "#{method} is called without its receiver from #{@method}") if @method.instance? != method.instance?

        method = with_defaults(method, args.size)
        IR::Call.new(method, nil, call_args(method, args, node), node)
      end

      def call_args(method, args, node)
        raise error(node, "#{method} takes #{method.params.size} arguments, not #{args.size}") unless args.size == method.params.size

        args.zip(method.params).map { |arg, (_, type)| value(arg, type) }
      end

      def constant_call(node, args, expected)
        names = constant_name(node.receiver)
        if names == %w[Array] && node.name == :new
          return block_array(args, node, expected) if node.block
          raise error(node, 'Array.new of the subset takes the size and a value, or the size and a block') unless args.size == 2

          type = expected.is_a?(Types::Array) ? Types.thawed(expected) : nil
          fill = expression(args[1], type&.elem)
          type ||= Types::Array.new(fill.type)
          raise error(node, 'the elements of Array.new need their type') if fill.type.is_a?(Types::Literal) && !expected

          return IR::FilledArray.new(type, value(args[0], Types::USIZE), coerce(fill, type.elem, node), node)
        end
        if names == %w[Set] && node.name == :new
          raise error(node, "Set.new needs its type from where it goes (#{expected || 'unknown'})") unless expected.is_a?(Types::Set)
          raise error(node, 'Set.new of the subset takes no arguments; add the members') unless args.empty?

          return IR::NewMap.new(type: expected, node:)
        end
        if node.name == :new && (record = @program.lookup(names, @method.owner, :records)).is_a?(Types::Record)
          raise error(node, "#{record} takes #{record.fields.size} values") unless args.size == record.fields.size

          return IR::Compose.new(record, args.zip(record.types).map { |v, t| value(v, t) }, node)
        end

        target = @program.lookup_namespace(names, @method.owner) or raise error(node, "unknown module #{names.join('::')}")
        raise error(node, "#{target.name} is Ruby only (@kikyo skip)") if target.skipped

        if node.name == :new && target.class? && !target.methods.key?(:new)
          raise error(node, 'external classes need an explicit self.new') if target.external

          return new_instance(target, args, node)
        end

        method = target.methods[node.name]
        raise error(node, "unknown method #{target.name}.#{node.name}") unless method
        raise error(node, "#{target.name}.#{node.name} is Ruby only (@kikyo skip)") if method.is_a?(Program::Skipped)
        return c_function_call(method, args, node, expected) if method.is_a?(Program::CFunctionMethod)
        raise error(node, "#{method} is an instance method") if method.instance?

        method = with_defaults(method, args.size)
        IR::Call.new(method, nil, call_args(method, args, node), node)
      end

      def index_value(index, type)
        return value(index, type) unless index.is_a?(Prism::InstanceVariableWriteNode) && type.is_a?(Types::Int)

        field = field_of(index.name, index)
        target = IR::FieldTarget.new(field, index)
        written = IR::AssignedIndex.new(target, value(index.value, field.type), index)
        coerce(written, type, index)
      end

      def checked_array(receiver, node)
        if receiver.is_a?(IR::FieldRef) && receiver.type.is_a?(Types::Optional) && receiver.type.inner.is_a?(Types::Array)
          return IR::CheckedUnwrap.new(receiver, node)
        end

        receiver
      end

      def array_call(array, name, args, node)
        elem = array.type.elem
        case name
        when :[]
          return slice(array, args, node) if args.size == 2
          raise error(node, '[] of an array takes an index (or a start and a length)') unless args.size == 1

          if array.is_a?(IR::CArrayField) && array.base.type.field_type(array.field).is_a?(Types::FixedArray)
            return IR::FixedElement.new(array.base, array.field, value(args[0], Types::USIZE), array.type.elem, node)
          end

          index = args.first
          offset = array.is_a?(IR::ConstRef) || array.is_a?(IR::FieldRef) ? index_value(index, Types::USIZE) : value(index, Types::USIZE)
          IR::Element.new(array, offset, :index, node)
        when :slice!
          raise error(node, 'slice! takes a start and length') unless args.size == 2

          slice(mutable(array, name, node), args, node, :remove_slice)
        when :pack
          unless elem == Types::INTS.fetch(:u8) && args.size == 1 && args[0].is_a?(Prism::StringNode) && args[0].unescaped == 'C*'
            raise error(node, "pack of the subset is pack('C*') of an array of u8")
          end

          IR::DupArray.new(array, Types::STRING, node)
        when :any?, :all?, :none?
          if name == :any? && args.empty? && node.block.nil?
            empty = builtin_call(Builtins.lookup(array.type, :empty?), array, [], node)
            return IR::Not.new(empty, node)
          end

          quantified(array, name, node)
        when :sort_by
          raise error(node, "#{name} takes no arguments") unless args.empty?

          IR::SortedCopy.new(array, sort_block(node, elem), node)
        when :sort_by! then raise error(node, 'sort_by! is a statement (its value is not used)')
        when :flatten
          raise error(node, "#{name} takes no arguments") unless args.empty?

          unless elem.is_a?(Types::Tuple) && elem != @program.project.bindings.range && elem.types.uniq.size == 1 && elem.types[0].is_a?(Types::Int)
            raise error(node, "flatten of an array of #{elem} (of the subset, of tuples of integers of one type)")
          end

          IR::Flatten.new(array, Types::Array.new(elem.types[0]), node, nil)
        when :bsearch_index
          raise error(node, 'bsearch_index gives nil if no element is found (nil is out of the subset): ' \
                            'write array.bsearch_index { ... } || default')
        else raise error(node, "a method of an array out of the subset: #{name}")
        end
      end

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
        args = node.arguments&.arguments || []
        return quantified_kind(array, name, args[0], node) if block.nil? && args.size == 1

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

      # `any?(Klass)` of an array of a union, as `any? { it.is_a?(Klass) }`.
      def quantified_kind(array, name, klass, node)
        union = union_of(array.type.elem)
        raise error(node, "#{name} of the subset takes a block or a class of a union") if union.nil?

        @scopes.push({})
        local = declare_param(:it, array.type.elem)
        cond = IR::IsA.new(IR::LocalRef.new(local, node), class_of(klass, union), node)
        IR::Quantified.new(QUANTIFIERS.fetch(name), array, [local], cond, node)
      ensure
        @scopes.pop if union
      end

      # An operand that may be negative (a difference) is asserted not to be, as a `u64`.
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

      def new_instance(klass, args, node)
        init = klass.methods[:initialize]
        init = nil unless init.is_a?(Program::MethodDecl)
        # Only project a tuple directly when repeating the read cannot
        # duplicate a call or observe a mutation by an earlier argument.
        members = []
        if args.last.is_a?(Prism::SplatNode)
          splat = args.last
          args = args[0...-1]
          tuple = expression(splat.expression)
          raise error(splat, 'a constructor splat needs a tuple') unless tuple.type.is_a?(Types::Tuple) && (IR.stable_read?(tuple) || tuple.is_a?(IR::Call))

          members = tuple.type.fields.map { IR::Member.new(tuple, it, splat) }
        end
        count = args.size + members.size
        init = with_defaults(init, count) if init
        params = init ? init.params : []
        raise error(node, "#{klass.name}.new takes #{params.size} arguments") unless count == params.size

        values = args.zip(params).map { |arg, (_, type)| value(arg, type) }
        unless members.empty?
          raise error(node, 'store arguments before a tuple splat in locals') unless values.all? { IR.stable_read?(it) }

          members.zip(params.drop(args.size)) do |item, (_, type)|
            raise error(node, 'store a tuple requiring conversion in a local before splatting') if tuple.is_a?(IR::Call) && type != item.type

            values << coerce(item, type, item.node)
          end
        end
        IR::NewInstance.new(Types::Instance.new(klass), init, values, node)
      end

      def slice(array, args, node, operation = :slice)
        IR::Slice.new(array, value(args[0], Types::USIZE), value(args[1], Types::USIZE), operation, node)
      end
    end
  end
end
