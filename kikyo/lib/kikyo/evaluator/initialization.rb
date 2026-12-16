# frozen_string_literal: true

require 'prism'
require_relative '../evaluator'

module Kikyo
  class Evaluator
    # Interpret constructors over field records. No application class is
    # instantiated. Calls across the selected source boundary need a hook.
    class Initialization < Evaluator
      class Instance
        attr_reader :klass, :fields

        def initialize(klass, **fields)
          @klass = klass
          @fields = fields
        end
      end

      Binding = Data.define(:receiver, :name)
      Frame = Data.define(:receiver, :definition, :args, :locals)

      def initialize(paths)
        super(nil)
        @methods = {}
        paths.each do |path|
          file = File.expand_path(path)
          tree = Prism.parse_file(file)
          raise ArgumentError, tree.errors.first.message unless tree.success?

          tree.value.breadth_first_search do |node|
            @methods[[file, node.location.start_line, node.name]] = node if node.is_a?(Prism::DefNode)
            false
          end
        end
        @hooks = {}
        @arrays = {}.compare_by_identity
        @depth = 0
      end

      # Use a bound Method for a singleton call and an UnboundMethod for an
      # instance call. The block receives the symbolic receiver first.
      def on(method, &block)
        @hooks[method] = block
      end

      def construct(klass, *)
        object = Instance.new(klass)
        invoke(object, :initialize, *)
        object
      end

      def invoke(object, name, *args)
        method = object.klass.instance_method(name)
        interpret(object, method, args)
      end

      private

      def interpret(object, method, args)
        return if method.owner == BasicObject && method.name == :initialize && args.empty?

        hook = @hooks[method]
        return hook.call(object, *args) if hook

        path, line = method.source_location
        path = File.expand_path(path) if path
        node = @methods[[path, line, method.name]]
        raise ArgumentError, "no initializer source for #{method}" unless node

        previous = @path
        @path = path
        @depth += 1
        begin
          raise error(node, 'initializer recursion limit') if @depth > 64

          frame = Frame.new(object, method, args, {})
          params = node.parameters
          required = params&.requireds || []
          optional = params&.optionals || []
          unless args.size.between?(required.size, required.size + optional.size) && params&.compact_child_nodes.to_a == required + optional
            raise error(node, "unsupported arguments for #{method.name}")
          end

          (required + optional).each_with_index { |param, i| frame.locals[param.name] = args.fetch(i) { read(param.value, frame) } }
          catch(:return) { read(node.body, frame) }
        ensure
          @depth -= 1
          @path = previous
        end
      end

      def constant(owner, name)
        loop do
          return owner.const_get(name, false) if owner.const_defined?(name, false)

          parent = owner.name.rpartition('::').first
          raise ArgumentError, "unknown initializer constant #{name}" if parent.empty?

          owner = Object.const_get(parent)
        end
      end

      def array(node, items)
        reserve(node, items.size)
        @arrays[items] = true
        items
      end

      def read(node, frame)
        return unless node

        reserve(node, 1)
        fields = frame.receiver.fields
        locals = frame.locals
        case node
        when Prism::StatementsNode then node.body.reduce(nil) { |_, item| read(item, frame) }
        when Prism::IntegerNode then node.value
        when Prism::SymbolNode then node.unescaped.to_sym
        when Prism::NilNode then nil
        when Prism::TrueNode then true
        when Prism::FalseNode then false
        when Prism::SelfNode then frame.receiver
        when Prism::ConstantReadNode then constant(frame.definition.owner, node.name)
        when Prism::ConstantPathNode then read(node.parent, frame).const_get(node.name, false)
        when Prism::ParenthesesNode then read(node.body, frame)
        when Prism::ElseNode then read(node.statements, frame)
        when Prism::LocalVariableReadNode then locals.fetch(node.name)
        when Prism::LocalVariableWriteNode
          raise error(node, 'unsupported outer local assignment') unless node.depth.zero?

          locals[node.name] = read(node.value, frame)
        when Prism::InstanceVariableReadNode then fields[field(node)]
        when Prism::InstanceVariableWriteNode then fields[field(node)] = read(node.value, frame)
        when Prism::InstanceVariableOperatorWriteNode
          fields[field(node)] = binary(node, node.binary_operator, fields.fetch(field(node)), read(node.value, frame))
        when Prism::LocalVariableOperatorWriteNode
          raise error(node, 'unsupported outer local assignment') unless node.depth.zero?

          locals[node.name] = binary(node, node.binary_operator, locals.fetch(node.name), read(node.value, frame))
        when Prism::MultiWriteNode
          values = read(node.value, frame)
          raise error(node, 'unsupported destructuring') unless values.is_a?(Array) && node.lefts.size == values.size && !node.rest && node.rights.empty?

          node.lefts.zip(values) do |target, value|
            raise error(target, 'expected field') unless target.is_a?(Prism::InstanceVariableTargetNode)

            fields[field(target)] = value
          end
          values
        when Prism::ArrayNode then array(node, node.elements.map { read(it, frame) })
        when Prism::HashNode, Prism::KeywordHashNode then node.elements.to_h { [read(it.key, frame), read(it.value, frame)] }
        when Prism::RangeNode
          first = read(node.left, frame)
          last = read(node.right, frame)
          raise error(node, 'expected finite integer range') unless first.is_a?(Integer) && last.is_a?(Integer)

          Range.new(first, last, node.exclude_end?)
        when Prism::IfNode then read(read(node.predicate, frame) ? node.statements : node.subsequent, frame)
        when Prism::AndNode then read(node.left, frame) && read(node.right, frame)
        when Prism::OrNode then read(node.left, frame) || read(node.right, frame)
        when Prism::WhileNode
          catch(:break) { read(node.statements, frame) while read(node.predicate, frame) }
        when Prism::BreakNode
          raise error(node, 'break with arguments') if node.arguments

          throw :break
        when Prism::ReturnNode
          raise error(node, 'expected one return value') unless node.arguments&.arguments&.one?

          throw :return, read(node.arguments.arguments.first, frame)
        when Prism::ForwardingSuperNode then interpret(frame.receiver, frame.definition.super_method, frame.args)
        when Prism::CallNode then send_call(node, frame)
        else raise error(node, "unsupported initializer expression #{node.type}")
        end
      end

      def field(node) = node.name.to_s.delete_prefix('@').to_sym

      def send_call(node, frame)
        raise error(node, 'unsupported safe navigation') if node.safe_navigation?

        receiver = node.receiver ? read(node.receiver, frame) : frame.receiver
        args = []
        node.arguments&.arguments&.each do |arg|
          if arg.is_a?(Prism::SplatNode)
            args.concat(read(arg.expression, frame))
          else
            args << read(arg, frame)
          end
        end
        name = node.name
        return iterate(node, frame, receiver) if node.block && args.empty?
        raise error(node, 'unsupported block') if node.block

        return Binding.new(receiver, args.first) if name == :method && args.one? && args.first.is_a?(Symbol)
        return invoke(receiver, name, *args) if receiver.is_a?(Instance)

        if receiver.is_a?(Module)
          hook = @hooks[receiver.method(name)]
          return hook.call(receiver, *args) if hook
          return construct(receiver, *args) if name == :new && receiver.is_a?(Class)
        end
        return receiver.fetch(*args) if receiver.is_a?(Hash) && name == :fetch && args.size.between?(1, 2)
        return receiver.step(*args) if receiver.is_a?(Integer) && name == :step && args.size == 2 && args.all?(Integer)

        if receiver.is_a?(Array)
          if name == :* && args.one? && args.first.is_a?(Integer) && args.first >= 0
            reserve(node, receiver.size * args.first)
            result = receiver * args.first
            @arrays[result] = true
            return result
          end
          if @arrays.key?(receiver)
            return receiver.clear if name == :clear && args.empty?
            return receiver.fill(args.first) if name == :fill && args.one?
            return receiver[args.first] = args.last if name == :[]= && args.size == 2 && args.first.is_a?(Integer) && args.first.between?(0, receiver.size - 1)
          end
        end
        return binary(node, name, receiver, args.first) if args.one?

        raise error(node, "unsupported initializer call #{name}")
      end

      def iterate(node, frame, receiver)
        block = node.block
        raise error(node, 'expected literal block') unless block.is_a?(Prism::BlockNode)

        parameters = block.parameters&.parameters
        params = parameters&.requireds || []
        unless parameters&.compact_child_nodes.to_a == params && params.size <= 1 && params.all?(Prism::RequiredParameterNode)
          raise error(node, 'expected at most one block argument')
        end

        if node.name == :times && receiver.is_a?(Integer)
          items = 0...receiver
        elsif node.name == :map && (receiver.is_a?(Range) || receiver.is_a?(Array))
          items = receiver
        else
          raise error(node, "unsupported initializer iteration #{node.name}")
        end
        reserve(node, items.size)
        result = items.map do |item|
          locals = frame.locals.dup
          locals[params.first.name] = item if params.one?
          read(block.body, frame.with(locals:))
        end
        return receiver if node.name == :times

        @arrays[result] = true
        result
      end
    end
  end
end
