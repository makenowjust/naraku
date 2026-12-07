# frozen_string_literal: true

require_relative 'error'
require_relative 'ir'

module Kikyo
  # The calls between the checked methods: the flags of the methods that
  # depend on the methods they call, and no recursion.
  module CallGraph
    module_function

    # Marks the methods that may fail (`fallible`: those that allocate, also
    # to sort, to add to a Hash or a Set, to copy the result of a stage, or in
    # a call of the C API, call a function of the C API that returns an error
    # code, raise, or call one that may fail; and those that clear an Array, a
    # Hash or a Set, which take the compiler as they do), those that may raise
    # `Naraku::C::Error` (`c_errors`), and the instance methods that use
    # `self` (`uses_self`: those that read or write an instance variable, or
    # call one that uses it on `self`), and gives each method the exception
    # classes that it may raise (`exceptions`: those of its `raise`, and those
    # of the methods it calls that it does not rescue).
    def mark(functions)
      calls = {}
      # The classes that the clauses of `RescueClasses` rescue, by its call.
      rescued = {}.compare_by_identity
      # The calls of the C API whose errors `RescueCall` rescues (each walked
      # after its `RescueCall`).
      rescued_c_calls = {}.compare_by_identity
      functions.each do |function|
        method = function.decl
        calls[method] = []
        method.uses_self = method.initializer?
        IR.walk(function.body) do |ir|
          case ir
          when IR::NewArray, IR::FilledArray, IR::DupArray, IR::Push, IR::RaisePattern, IR::RaiseInternal,
               IR::Concat, IR::SortedCopy, IR::SortInPlace, IR::ArrayLiteral, IR::NewMap, IR::MapCache, IR::MapPut,
               IR::SetAdd, IR::SetMerge, IR::PushValue, IR::Uniq, IR::Flatten, IR::Slice, IR::Stage, IR::CArrayField,
               IR::Clear
            method.fallible = true
          when IR::RescueCall then rescued_c_calls[ir.call] = true
          when IR::CCall
            method.fallible = true if ir.fallible?
            method.c_errors = true if ir.function.error? && !rescued_c_calls.key?(ir)
          when IR::RaiseException
            method.fallible = true
            method.exceptions |= [ir.exception]
          when IR::RaiseCError
            method.fallible = true
            method.c_errors = true
          when IR::NewInstance
            method.fallible = true
            # A call of `initialize` on the new instance (not on `self`).
            calls[method] << IR::Call.new(ir.init, ir, ir.args, ir.node) if ir.init
          when IR::FieldRef, IR::FieldTarget then method.uses_self = true
          when IR::RescueClasses then rescued[ir.call] = ir.clauses.flat_map(&:exceptions)
          when IR::Call then calls[method] << ir
          end
        end
      end
      no_recursion(calls)
      propagate(calls, :fallible) { true }
      propagate(calls, :c_errors) { true }
      propagate(calls, :uses_self) { |call| call.callee.instance? && call.receiver.nil? }
      propagate_exceptions(calls, rescued)
    end

    # Adds to the exceptions of each method those of the methods it calls but
    # those that it rescues, until no other one has more.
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

    # The C of the compiler has no recursion (whose depth would grow with the
    # input): a method that calls itself, directly or not, is out of the
    # subset.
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

    # Sets the flag `name` of the methods that call one that has it (by a
    # call for which the block is true), until no other one has it.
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
