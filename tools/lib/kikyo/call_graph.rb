# frozen_string_literal: true

require_relative 'error'
require_relative 'ir'

module Kikyo
  # The calls between the checked methods: the flags of the methods that
  # depend on the methods they call, and no recursion.
  module CallGraph
    module_function

    # Marks the methods that may fail (`fallible`: those that allocate, also
    # to sort or to add to a Hash or a Set, raise, or call one that may fail),
    # and the instance methods
    # that use `self` (`uses_self`: those that read or write an instance
    # variable, or call one that uses it on `self`).
    def mark(functions)
      calls = {}
      functions.each do |function|
        method = function.decl
        calls[method] = []
        method.uses_self = method.initializer?
        IR.walk(function.body) do |ir|
          case ir
          when IR::NewArray, IR::FilledArray, IR::DupArray, IR::Push, IR::RaisePattern, IR::RaiseInternal,
               IR::Concat, IR::SortedCopy, IR::SortInPlace, IR::ArrayLiteral, IR::NewMap, IR::MapCache, IR::MapPut,
               IR::SetAdd, IR::SetMerge, IR::PushValue, IR::Uniq, IR::Flatten, IR::Slice
            method.fallible = true
          when IR::NewInstance
            method.fallible = true
            # A call of `initialize` on the new instance (not on `self`).
            calls[method] << IR::Call.new(ir.init, ir, ir.args, ir.node) if ir.init
          when IR::FieldRef, IR::FieldTarget then method.uses_self = true
          when IR::Call then calls[method] << ir
          end
        end
      end
      no_recursion(calls)
      propagate(calls, :fallible) { true }
      propagate(calls, :uses_self) { |call| call.callee.instance? && call.receiver.nil? }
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
