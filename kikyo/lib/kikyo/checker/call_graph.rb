# frozen_string_literal: true

require_relative '../error'
require_relative '../ir'

module Kikyo
  class Checker
    module CallGraph
      module_function

      # A `clear` makes a method fallible, as it takes the compiler as an allocation does. A method of
      # `@kikyo no_arena` that only raises or calls such methods takes the compiler without an arena (`throws`).
      def mark(functions, allow_recursion:)
        calls = {}
        rescued = {}.compare_by_identity
        # Filled by each `RescueCall` before the walk reaches its call.
        rescued_c_calls = {}.compare_by_identity
        functions.each do |function|
          method = function.decl
          calls[method] = []
          raises(method) if method.body_of
          method.uses_self = method.initializer?
          IR.walk(function.body) do |ir|
            case ir
            when IR::NewArray, IR::FilledArray, IR::DupArray, IR::Append, IR::Concat, IR::SortedCopy, IR::SortInPlace, IR::ArrayLiteral,
                 IR::NewMap, IR::ArrayCache, IR::MapCache, IR::MapPut, IR::SetAdd, IR::SetMerge, IR::Uniq, IR::Flatten, IR::Slice,
                 IR::ArenaBoundary, IR::MapArray, IR::BlockArray, IR::Freeze
              method.requires_escape_analysis = method.fallible = true
            when IR::Clear
              method.fallible = true
              method.requires_escape_analysis = true unless ir.target.type.is_a?(Types::Array) && !Types.arena?(ir.target.type.elem)
            when IR::Push, IR::PushValue then method.fallible = true
            when IR::ArrayMutation then method.fallible = true if ir.grows?
            # A view that a method of `@kikyo no_arena` keeps is an error where it is written.
            when IR::CArrayField then method.requires_escape_analysis = method.fallible = true unless method.no_arena && ir.view?
            when IR::RescueCall then rescued_c_calls[ir.call] = true
            when IR::CCall
              if ir.function.outputs.any?(&:allocates?) then method.requires_escape_analysis = method.fallible = true
              elsif ir.fallible? then raises(method)
              end
              method.c_errors = true if ir.function.error? && !rescued_c_calls.key?(ir)
            when IR::Element then raises(method) if ir.which == :required
            when IR::CheckedUnwrap, IR::RaisePattern, IR::RaiseInternal then raises(method)
            when IR::RaiseException
              raises(method)
              method.exceptions |= [ir.exception]
            when IR::RaiseCError
              raises(method)
              method.c_errors = true
            when IR::NewInstance
              method.requires_escape_analysis = method.fallible = true
              calls[method] << IR::Call.new(ir.init, ir, ir.args, ir.node) if ir.init
            when IR::SelfRef, IR::FieldRef, IR::FieldTarget then method.uses_self = true
            when IR::RescueClasses
              raises(method)
              rescued[ir.call] = ir.clauses.flat_map(&:exceptions)
            when IR::Call then calls[method] << ir
            end
          end
        end
        no_recursion(calls) unless allow_recursion
        propagate_arenas(calls)
        propagate(calls, :requires_escape_analysis) { !it.callee.arena_selector } if allow_recursion
        propagate(calls, :c_errors) { true }
        propagate(calls, :uses_self) { |call| call.callee.instance? && call.receiver.nil? }
        propagate_exceptions(calls, rescued)
        mark_rescued(calls, rescued.keys.map(&:callee))
      end

      # The errors before a `rescue` release the scratch arenas of the methods
      # that they leave. Calls that cross an arena boundary are restricted
      # to functions invoked directly from C.
      def mark_rescued(calls, bodies)
        queue = bodies.dup
        until queue.empty?
          method = queue.shift
          next if method.rescued

          method.rescued = true
          calls.fetch(method, []).each { queue << it.callee }
        end
      end

      def raises(method)
        if method.no_arena
          method.throws = true
        else
          method.fallible = true
        end
      end

      # A method that is not of `@kikyo no_arena` takes an arena to call one that throws.
      def propagate_arenas(calls)
        loop do
          changed = false
          calls.each do |method, list|
            list.each do |call|
              callee = call.callee
              if !method.fallible && (callee.fallible || (!method.no_arena && callee.throws))
                method.fallible = true
                changed = true
              end
              next unless method.no_arena && !method.throws && callee.throws

              method.throws = true
              changed = true
            end
          end
          break unless changed
        end
      end

      def propagate_exceptions(calls, rescued)
        loop do
          changed = false
          calls.each do |method, list|
            list.each do |call|
              raised = call.callee.exceptions - rescued.fetch(call, [])
              next if (raised - method.exceptions).empty?

              method.exceptions |= raised
              changed = true
            end
          end
          break unless changed
        end
      end

      # No recursion, whose depth in C would grow with the input.
      def no_recursion(calls)
        state = {}
        visit = lambda do |method, path|
          return if state[method] == :done

          if state[method] == :visiting
            caller, call = path.last
            raise Error.at(caller.file.path, call.node, "a recursion: #{caller} calls #{method}, which calls #{caller}")
          end

          state[method] = :visiting
          calls.fetch(method, []).each { visit.call(it.callee, [*path, [method, it]]) }
          state[method] = :done
        end
        calls.each_key { visit.call(it, []) }
      end

      def propagate(calls, name)
        loop do
          changed = false
          calls.each do |method, list|
            next if method.public_send(name)
            next unless list.any? { |call| call.callee.public_send(name) && yield(call) }

            method.public_send(:"#{name}=", true)
            changed = true
          end
          break unless changed
        end
      end
    end
  end
end
