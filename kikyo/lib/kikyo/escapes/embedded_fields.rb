# frozen_string_literal: true

require_relative '../ir'
require_relative '../types'

module Kikyo
  class Escapes
    # The instance variables of containers that the struct of the instance has
    # in it, not behind a pointer; reading one gives its address in the
    # instance. Such a container is set once, by `initialize` out of a loop, to
    # one that nothing else has, and no other object or result copied
    # across an arena boundary references it, so that its address is the object of Ruby.
    class EmbeddedFields
      CONTAINERS = [Types::Array, Types::Str, Types::Map, Types::Set].freeze

      # The values that are new objects.
      FRESH = [IR::NewArray, IR::NewMap, IR::FilledArray, IR::ArrayLiteral, IR::DupArray, IR::Slice, IR::Concat,
               IR::SortedCopy, IR::Uniq, IR::Flatten, IR::CArrayField, IR::MapArray, IR::BlockArray].freeze

      LOOPS = [IR::While, IR::Loop, IR::Each, IR::Times, IR::MapArray, IR::BlockArray].freeze

      def initialize(functions, analyses)
        @analyses = analyses
        writes = Hash.new { |h, k| h[k] = [] }
        functions.each do |function|
          visit(function.body, false) do |ir, in_loop|
            case ir
            when IR::FieldTarget then writes[[function.decl.namespace, ir.field.name]] << nil
            when IR::InstanceFieldTarget then writes[[ir.instance.type.klass, ir.field.name]] << nil
            when IR::Assign
              next unless ir.target.is_a?(IR::FieldTarget) && function.decl.initializer? && !in_loop

              writes[[function.decl.namespace, ir.target.field.name]] << ir
            end
          end
        end
        shared = shared_keys
        @fields = {}.compare_by_identity
        writes.each do |(ns, name), list|
          # The target of the assignment is also in the list.
          next unless list.size == 2 && list.compact.size == 1
          next unless CONTAINERS.any? { ns.fields.fetch(name).type.is_a?(it) }
          next if shared.include?(Escapes.field_key(ns, name)) || !fresh?(list.compact[0].value)

          (@fields[ns] ||= Set.new) << name
        end
        @keys = @fields.flat_map { |ns, names| names.map { Escapes.field_key(ns, it) } }.to_set
      end

      def embedded?(namespace, name) = @fields[namespace]&.include?(name) || false

      # An object that has one of them may be reachable after the function of
      # `analysis` returns if the container may be.
      def escape_owners(analysis)
        return if @keys.empty?

        loop do
          found = analysis.owners.each_pair.lazy.filter_map do |child, list|
            child.find.escapes && list.find { |node, key| @keys.include?(key) && !node.find.escapes }
          end.first
          break unless found

          analysis.escape(found[0])
        end
      end

      private

      def visit(node, in_loop, &)
        case node
        when ::Array then node.each { visit(it, in_loop, &) }
        else
          return unless IR.node?(node)

          yield node, in_loop
          inner = in_loop || LOOPS.any? { node.is_a?(it) }
          node.to_h.each_value { visit(it, inner, &) }
        end
      end

      # The keys of the parts that an object has with another, or that cross
      # an arena boundary.
      def shared_keys
        keys = Set.new
        @analyses.each_value do |analysis|
          owners = analysis.owners
          owners.each_value do |list|
            next if list.size == 1

            list.each { keys << it[1] }
          end
          next unless analysis.function.decl.arena_boundary

          analysis.result_nodes.each { |node| owners[node.find].each { keys << it[1] } }
        end
        keys
      end

      def fresh?(ir)
        return true if FRESH.any? { ir.is_a?(it) }
        return false unless ir.is_a?(IR::Call) && !ir.callee.external

        analysis = @analyses.fetch(ir.callee)
        summary = analysis.summary
        reached = Set.new
        stack = [summary.self_port, *summary.params].compact
        until stack.empty?
          index = stack.pop
          next unless reached.add?(index)

          stack.concat(summary.parts[index].values.compact)
        end
        summary.result.none? { reached.include?(it) } && analysis.result_nodes.none? { it.find.constant || it.find.frozen }
      end
    end
  end
end
