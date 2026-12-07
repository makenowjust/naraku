# frozen_string_literal: true

require_relative 'error'

module Kikyo
  class Escapes
    # The checks of the Arrays that a function of the C API gives read in
    # place (an output `:view` or `:ranges` of `CApi::Signature`), for
    # `Escapes`: their items are those of C, so a write of one of the objects
    # of their class (`<<`, `push`, `pop`, `[]=`, `clear`, `sort_by!`), or a
    # call of a method or a stage that may write one of them (by its
    # summary), is an error.
    module Views
      private

      # The place `ir` may write the objects of `nodes` (`callee`, the
      # function that it calls, if it is a call).
      def write(ir, nodes, callee = nil)
        nodes.each { it.find.written = true }
        @writes << [ir, nodes, callee]
      end

      # An error for a place that may write an Array read in place from C.
      def check_writes
        @writes.each do |ir, nodes, callee|
          view = nodes.map { it.find.view }.compact.first or next

          who = callee ? "#{callee} may write" : 'this may write'
          raise Error.at(@function.decl.file.path, ir.node,
                         "#{who} an Array that #{view} gives read in place (its items are those of C)")
        end
      end

      # The call of the stage `callee` (the place `ir`) with the classes
      # `values` of its arguments: the classes that it may write (by its
      # summary), which it takes as they are (not one class where it reaches
      # one from two ports).
      def stage_writes(ir, callee, values)
        summary = @analyses.fetch(callee).summary
        seen = {}
        visit = lambda do |index, nodes|
          return if index.nil? || nodes.empty? || seen.key?([index, roots(nodes)])

          seen[[index, roots(nodes)]] = true
          write(ir, nodes, callee) if summary.written[index]
          summary.parts[index].each { |key, inner| visit.call(inner, part(nodes, key)) }
        end
        summary.params.zip(values) { |index, nodes| visit.call(index, nodes) }
      end
    end
  end
end
