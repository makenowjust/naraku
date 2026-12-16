# frozen_string_literal: true

require_relative '../ir'

module Kikyo
  class CEmitter
    # Where the locals of a function are declared: at their first assignment
    # if it is directly in the innermost block that has all their uses, and
    # otherwise at the top of that block, or of the function if that block is
    # in a loop, to keep the value from a turn to the next.
    class Placement
      attr_reader :root

      def initialize(function)
        @ids = {}.compare_by_identity
        @uses = Hash.new { |h, k| h[k] = [] }.compare_by_identity
        @first = {}.compare_by_identity
        @in_loop = {}
        @root = id_of(function.body)
        @tops = Hash.new { |h, k| h[k] = [] }
        @own = function.params.to_h { [it, true] }.compare_by_identity
        visit_block(function.body, [@root], false)
        place
      end

      def id_of(stmts) = @ids[stmts] ||= @ids.size

      def top_of(id) = @tops[id]

      private

      def visit_block(stmts, path, in_loop)
        @in_loop[path.last] = in_loop
        stmts.each do |stmt|
          case stmt
          when IR::If
            visit_expr(stmt.cond, path, stmt)
            visit_block(stmt.then_body, [*path, id_of(stmt.then_body)], in_loop)
            visit_block(stmt.else_body, [*path, id_of(stmt.else_body)], in_loop)
          when IR::Case
            visit_expr(stmt.subject, path, stmt)
            stmt.arms.each { visit_block(it[1], [*path, id_of(it[1])], in_loop) }
            visit_block(stmt.else_body, [*path, id_of(stmt.else_body)], in_loop)
          when IR::While
            visit_expr(stmt.cond, path, stmt)
            visit_block(stmt.body, [*path, id_of(stmt.body)], true)
          when IR::Loop then visit_block(stmt.body, [*path, id_of(stmt.body)], true)
          when IR::Each
            visit_expr(stmt.array, path, stmt)
            [*stmt.params, stmt.index].compact.each { @own[it] = true }
            visit_block(stmt.body, [*path, id_of(stmt.body)], true)
          when IR::Times
            visit_expr(stmt.count, path, stmt)
            @own[stmt.index] = true if stmt.index
            visit_block(stmt.body, [*path, id_of(stmt.body)], true)
          when IR::RescueCall
            visit_block([stmt.stmt], path, in_loop)
            @own[stmt.exception] = true if stmt.exception
            visit_block(stmt.handler, [*path, id_of(stmt.handler)], in_loop)
          when IR::RescueClasses
            visit_expr(stmt.call, path, stmt)
            visit_block(stmt.cleanup, [*path, id_of(stmt.cleanup)], in_loop) if stmt.cleanup
            stmt.clauses.each { visit_block(it.handler, [*path, id_of(it.handler)], in_loop) }
          else visit_expr(stmt, path, stmt)
          end
        end
      end

      # The body of `map` or `Array.new` is a block of a loop in the expression.
      def visit_expr(ir, path, stmt)
        case ir
        when ::Array then ir.each { visit_expr(it, path, stmt) }
        when IR::MapArray, IR::BlockArray
          map = ir.is_a?(IR::MapArray)
          visit_expr(map ? ir.array : ir.size, path, stmt)
          (map ? ir.params : [ir.index]).compact.each { @own[it] = true }
          inner = [*path, id_of(ir.body)]
          visit_block(ir.body, inner, true)
          visit_expr(ir.value, inner, ir)
        else
          return unless IR.node?(ir)

          case ir
          when IR::LocalRef, IR::LocalTarget then use(ir.local, path, stmt)
          when IR::Quantified then ir.params.compact.each { @own[it] = true }
          when IR::Block then IR.walk(ir.body) { |inner| @own[inner.local] = true if inner.is_a?(IR::LocalRef) && ir.captures.none? { it.equal?(inner.local) } }
          end
          ir.to_h.each_value { visit_expr(it, path, stmt) }
        end
      end

      def use(local, path, stmt)
        @uses[local] << path
        @first[local] ||= [stmt, path]
      end

      def place
        @uses.each do |local, paths|
          next if @own[local]

          common = paths.reduce { |a, b| a.take_while.with_index { |id, i| b[i] == id } }
          stmt, path = @first[local]
          value, targets =
            case stmt
            when IR::Assign, IR::ArenaBoundary then [stmt.is_a?(IR::Assign) ? stmt.value : stmt.call, [stmt.target]]
            when IR::CResults then [stmt.call, stmt.targets]
            end
          direct = value && targets.any? { it.is_a?(IR::LocalTarget) && it.local.equal?(local) } && path == common &&
                   !uses_in?(value, local)
          next if direct

          common = [@root] if @in_loop[common.last]
          @tops[common.last] << local
        end
      end

      def uses_in?(node, local)
        found = false
        IR.walk(node) { found = true if it.is_a?(IR::LocalRef) && it.local.equal?(local) }
        found
      end
    end
  end
end
