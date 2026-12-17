# frozen_string_literal: true

require_relative 'error'

module Kikyo
  # Evaluate a closed subset of Prism expressions. A block is compiled
  # once so a large map need not walk the syntax tree for every element.
  class Evaluator
    INTEGER_OPS = %i[<< >> | & ^ + - * / % [] == != < <= > >=].freeze

    def initialize(path, &constant)
      @path = path
      @constant = constant
      @remaining = 8_388_608
    end

    def evaluate(node)
      expression(node).call({})
    end

    private

    def error(node, message) = Error.at(@path, node, message)

    # Limit eagerly materialized collections, including nested maps.
    def reserve(node, count)
      @remaining -= count
      raise error(node, 'constant evaluation exceeded the element limit') if @remaining.negative?
    end

    def expression(node)
      case node
      when Prism::IntegerNode then literal(node.value)
      when Prism::SymbolNode then literal(node.unescaped.to_sym)
      when Prism::StringNode then literal(node.unescaped)
      when Prism::TrueNode then literal(true)
      when Prism::FalseNode then literal(false)
      when Prism::ConstantReadNode then literal(@constant.call(node))
      when Prism::ParenthesesNode then expression(node.body)
      when Prism::StatementsNode
        steps = node.body.map { expression(it) }
        return steps.first if steps.one?

        lambda do |env|
          result = nil
          steps.each { |step| result = step.call(env) }
          result
        end
      when Prism::LocalVariableReadNode
        name = node.name
        ->(env) { env.fetch(name) { raise error(node, "unknown local in constant: #{name}") } }
      when Prism::LocalVariableWriteNode
        raise error(node, 'a constant block cannot change an outer variable') unless node.depth.zero?

        name = node.name
        value = expression(node.value)
        ->(env) { env[name] = value.call(env) }
      when Prism::ArrayNode
        items = node.elements.map { expression(it) }
        ->(env) { items.map { it.call(env) } }
      when Prism::HashNode
        pairs = node.elements.map do |pair|
          raise error(pair, 'unsupported constant hash entry') unless pair.is_a?(Prism::AssocNode)

          [expression(pair.key), expression(pair.value)]
        end
        ->(env) { pairs.to_h { |key, value| [key.call(env), value.call(env)] } }
      when Prism::RangeNode
        raise error(node, 'expected finite range') unless node.left && node.right

        first = expression(node.left)
        last = expression(node.right)
        lambda do |env|
          a = first.call(env)
          b = last.call(env)
          raise error(node, 'expected integer range') unless a.is_a?(Integer) && b.is_a?(Integer)

          Range.new(a, b, node.exclude_end?)
        end
      when Prism::IfNode
        test = expression(node.predicate)
        yes = expression(node.statements)
        no = expression(node.subsequent)
        ->(env) { test.call(env) ? yes.call(env) : no.call(env) }
      when Prism::ElseNode then expression(node.statements)
      when nil, Prism::NilNode then literal(nil)
      when Prism::CallNode then call(node)
      else raise error(node, "an expression out of a constant: #{node.type}")
      end
    end

    def literal(value) = ->(_) { value }

    def call(node)
      name = node.name
      raise error(node, "an operation out of a constant: #{name}") unless node.receiver && !node.safe_navigation?

      receiver = expression(node.receiver)
      args = node.arguments&.arguments || []
      return map(node, receiver) if name == :map && args.empty? && node.block.is_a?(Prism::BlockNode)

      raise error(node, "an operation out of a constant: #{name}") if node.block || args.size > 1
      return ->(env) { unary(node, receiver.call(env)) } if args.empty?

      arg = expression(args.first)
      integer_op = INTEGER_OPS.include?(name)
      division = %i[/ %].include?(name)
      lambda do |env|
        left = receiver.call(env)
        right = arg.call(env)
        if integer_op && left.is_a?(Integer) && right.is_a?(Integer)
          raise error(node, 'division by zero in a constant') if division && right.zero?

          left.public_send(name, right)
        else
          collection_operation(node, name, left, right)
        end
      end
    end

    def map(node, receiver)
      params = node.block.parameters
      unless params.is_a?(Prism::BlockParametersNode) && params.parameters&.compact_child_nodes&.one? &&
             params.parameters.requireds.first.is_a?(Prism::RequiredParameterNode)
        raise error(node, 'a constant map needs one parameter')
      end

      name = params.parameters.requireds.first.name
      locals = node.block.locals - [name]
      body = expression(node.block.body)
      lambda do |env|
        items = receiver.call(env)
        raise error(node, 'expected array or range for map') unless items.is_a?(Array) || items.is_a?(Range)

        reserve(node, items.size)
        # Reuse the captured environment, clearing block locals on each iteration.
        scope = env.dup
        items.map do |item|
          locals.each { |local| scope.delete(local) }
          scope[name] = item
          body.call(scope)
        end
      end
    end

    def unary(node, value)
      case node.name
      when :to_a
        reserve(node, value.size) if value.is_a?(Range)
        return value.to_a if value.is_a?(Range) || value.is_a?(Array)
      when :reverse then return value.reverse if value.is_a?(Array) || value.is_a?(String)
      when :transpose then return value.transpose if value.is_a?(Array)
      when :size, :length then return value.size if value.is_a?(Array) || value.is_a?(String) || value.is_a?(Hash)
      when :freeze then return value
      end
      raise error(node, "an operation out of a constant: #{node.name}")
    rescue IndexError, TypeError => e
      raise error(node, e.message)
    end

    def collection_operation(node, name, left, right)
      if name == :+
        if (left.is_a?(Array) && right.is_a?(Array)) || (left.is_a?(String) && right.is_a?(String))
          reserve(node, left.size + right.size)
          return left + right
        end
      elsif name == :[]
        return left[right] if left.is_a?(Hash) || (left.is_a?(Array) && right.is_a?(Integer))
      end
      raise error(node, "an operation out of a constant: #{name}")
    end
  end
end
