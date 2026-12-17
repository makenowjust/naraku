# frozen_string_literal: true

module Kikyo
  class Checker
    # An arena boundary invalidates the caller's arena objects. The result
    # is copied out before the runtime releases the callee's arenas.
    module ArenaBoundaries
      private

      def arena_boundary_statements(body, params)
        boundaries = {}.compare_by_identity
        body = body.map do |stmt|
          boundary = arena_boundary_of(stmt)
          boundaries[boundary.call] = true if boundary
          boundary || stmt
        end
        IR.walk(body) do |ir|
          next unless ir.is_a?(IR::Call) && ir.callee.arena_boundary && !boundaries.key?(ir)

          raise error(ir.node, "call #{ir.callee.name} at the top level of the method body because it crosses an arena boundary")
        end
        return body if boundaries.empty?

        raise error(boundaries.first[0].node, "instance method #{@method.name} cannot cross an arena boundary because it releases self") if @method.instance?

        body.each_with_index { |stmt, i| check_reads_after_boundary(body, params, i) if stmt.is_a?(IR::ArenaBoundary) }
        body
      end

      def arena_boundary_of(stmt)
        case stmt
        when IR::Assign
          call = stmt.value
          return nil unless call.is_a?(IR::Call) && call.callee.arena_boundary && stmt.target.is_a?(IR::LocalTarget)

          IR::ArenaBoundary.new(stmt.target, call, stmt.node)
        when IR::Perform
          call = stmt.call
          return nil unless call.is_a?(IR::Call) && call.callee.arena_boundary
          raise error(stmt.node, "assign the result of #{call.callee.name} to a local at the arena boundary") unless call.type == Types::VOID

          IR::ArenaBoundary.new(nil, call, stmt.node)
        end
      end

      def check_reads_after_boundary(body, params, index)
        boundary = body[index]
        before = [*params, *locals_in(body[0...index]), *locals_in(boundary.call)]
        result = boundary.target&.local
        IR.walk(body[(index + 1)..]) do |ir|
          next unless ir.is_a?(IR::LocalRef)

          local = ir.local
          next if local.equal?(result) || !Types.arena?(local.type) || before.none? { it.equal?(local) }

          raise error(ir.node, "#{local.name} is read after #{boundary.call.callee.name} released its arena at the boundary")
        end
      end

      def locals_in(node)
        found = []
        IR.walk(node) { found << it.local if it.is_a?(IR::LocalRef) || it.is_a?(IR::LocalTarget) }
        found
      end

      def check_arena_boundary_callers(functions)
        callers = functions.select { |function| function.body.any?(IR::ArenaBoundary) }.map(&:decl)
        functions.each do |function|
          IR.walk(function.body) do |ir|
            callee =
              case ir
              when IR::Call then ir.callee
              when IR::NewInstance then ir.init
              end
            next unless callee && callers.any? { it.equal?(callee) }

            raise Error.at(function.decl.file.path, ir.node, "#{callee} crosses an arena boundary and can only be called from C")
          end
          copied_without_recursion(function.decl) if function.decl.arena_boundary
        end
      end

      def copied_without_recursion(method)
        CCopies.order([method.return_type])
      rescue CCopies::Recursive => e
        raise Error.at(method.file.path, method.node, "#{method.name} cannot copy recursive type #{e.type} across an arena boundary")
      end
    end
  end
end
