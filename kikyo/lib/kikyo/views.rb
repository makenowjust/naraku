# frozen_string_literal: true

require_relative 'error'

module Kikyo
  class Escapes
    # The Arrays that a function of the C API gives read in place have the
    # items of C, so a write of one of the objects of their class is an error.
    module Views
      private

      def write(ir, nodes, callee = nil)
        nodes.each { it.find.written = true }
        @writes << [ir, nodes, callee]
      end

      def check_writes
        @writes.each do |ir, nodes, callee|
          view = nodes.map { it.find.view }.compact.first or next

          who = callee ? "#{callee} may write" : 'this may write'
          raise Error.at(@function.decl.file.path, ir.node,
                         "#{who} an Array that #{view} gives read in place (its items are those of C)")
        end
      end

      # The classes that the stage `callee` may write by its summary, taken as
      # they are, not as one class where it reaches one from two ports.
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
