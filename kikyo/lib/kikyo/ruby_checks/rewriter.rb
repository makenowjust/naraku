# frozen_string_literal: true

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
          case ir
          when IR::Arith, IR::Negate then int(ir.node, ir.type) if ir.overflow
          when IR::Convert then int(ir.node, ir.type) if ir.check
          when IR::Divisor then edit(ir.node, [:int, 1, ir.type.max, where(ir.node)])
          when IR::Element, IR::ElementTarget then element(ir)
          when IR::GetByte then edit(ir.node.arguments.arguments[0], [:index, ir.node.receiver, where(ir.node)])
          when IR::ArrayMax, IR::Pop, IR::Drop then edit(ir.node.receiver, [:nonempty, where(ir.node)])
          when IR::Some then int(ir.value.node, ir.type.inner, ir.type.inner.max - 1) if ir.check
          when IR::BitsBit then edit(ir.index.node, [:int, 0, ir.type.width - 1, where(ir.node)])
          when IR::BitsOp then edit(ir.right.node, [:int, 0, ir.left.type.width, where(ir.node)]) if ir.op == :>>
          when IR::Bitwise
            if ir.check
              edit(ir.right.node, [:int, 0, ir.type.max.bit_length - 1, where(ir.node)])
              int(ir.node, ir.type) if ir.op == :<<
            end
          when IR::Slice then edit(ir.start.node, [:start, ir.node.receiver, where(ir.node)])
          when IR::ByteView then edit(ir.node, [:byteslice, ir.node, where(ir.node)])
          end
        end
      end

      def int(node, type, max = type.max) = edit(node, [:int, type.min, max, where(node)])

      def edit(node, edit) = (@edits[node] ||= []) << edit

      def element(ir)
        node = ir.node
        receiver = node.receiver
        if ir.is_a?(IR::Element) && ir.which != :index
          edit(receiver, [:nonempty, where(node)])
        else
          index = node.arguments.arguments[0]
          edit(index, [:index, receiver, where(node)])
        end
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
        in [:index, receiver, where] then "#{CHECKS}.index((#{rewrite(receiver)}), (#{text}), #{where.dump})"
        in [:start, receiver, where] then "#{CHECKS}.start((#{rewrite(receiver)}), (#{text}), #{where.dump})"
        in [:nonempty, where] then "#{CHECKS}.nonempty((#{text}), #{where.dump})"
        in [:byteslice, node, where]
          start, length = node.arguments.arguments.map { rewrite(it) }
          "#{CHECKS}.byteslice((#{rewrite(node.receiver)}), (#{start}), (#{length}), #{where.dump})"
        end
      end
    end
  end
end
