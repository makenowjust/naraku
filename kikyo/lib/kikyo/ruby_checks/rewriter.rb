# frozen_string_literal: true

require_relative '../checks'

module Kikyo
  module RubyChecks
    class Rewriter
      CHECKS = '::Kikyo::RubyChecks'

      def initialize(source)
        @source = source
        @edits = {}.compare_by_identity
        @path = nil
      end

      def add(function)
        @path = function.decl.file.path
        IR.walk(function.body) do |ir|
          check = Checks.for(ir)
          next unless check

          node = ir.node
          case check
          when Checks::RequiredValue then edit(node, [:required, where(node)])
          when Checks::IntegerRange then edit(check.value.node, [:int, check.min, check.max, where(check.value.node)])
          when Checks::Shift
            edit(check.count.node, [:int, 0, check.width - 1, where(node)])
            edit(node, [:int, check.result.min, check.result.max, where(node)]) if check.result
          when Checks::NonEmpty then edit(node.receiver, [:nonempty, where(node)])
          when Checks::Index, Checks::SliceStart
            next if node.is_a?(Prism::CallNode) && node.name == :fill

            edit(node.receiver, [:access, where(node)])
          when Checks::SliceBounds
            if ir.is_a?(IR::SwapSlices)
              edit(node.lefts.first.receiver, [:capacity, check.start + check.length, where(node)])
            else
              edit(node.receiver, [:access, where(node)])
            end
          else raise "unsupported Ruby check #{check.class}"
          end
        end
      end

      def edit(node, edit)
        edits = (@edits[node] ||= [])
        edits << edit unless edits.include?(edit)
      end

      def where(node) = "#{@path}:#{node.location.start_line}"

      def rewrite(node)
        text = +''
        pos = node.location.start_offset
        node.compact_child_nodes.sort_by { it.location.start_offset }.each do |child|
          location = child.location
          next if location.start_offset < pos

          text << @source.byteslice(pos, location.start_offset - pos)
          text << rewrite(child)
          pos = location.end_offset
        end
        text << @source.byteslice(pos, node.location.end_offset - pos)
        @edits.fetch(node, []).reduce(text) { |inner, edit| check(inner, edit) }
      end

      def check(text, edit)
        case edit
        in [:int, min, max, where] then "#{CHECKS}.int((#{text}), #{min}, #{max}, #{where.dump})"
        in [:required, where] then "#{CHECKS}.required((#{text}), #{where.dump})"
        in [:access, where] then "#{CHECKS}::Access.new((#{text}), #{where.dump})"
        in [:capacity, size, where] then "#{CHECKS}.capacity((#{text}), #{size}, #{where.dump})"
        in [:nonempty, where] then "#{CHECKS}.nonempty((#{text}), #{where.dump})"
        end
      end
    end
  end
end
