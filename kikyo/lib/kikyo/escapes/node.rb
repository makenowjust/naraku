# frozen_string_literal: true

module Kikyo
  class Escapes
    # A class of objects. Only its root (`find`) has `parts`. `dirty` is
    # whether one of them may be allocated or grown in `arena`.
    class Node
      attr_accessor :parent, :escapes, :dirty, :constant, :written, :view, :frozen, :stored
      attr_reader :parts

      def initialize(dirty: false, constant: false)
        @parts = {}
        @dirty = dirty
        @constant = constant
      end

      def find
        node = self
        node = node.parent while node.parent
        node
      end
    end
  end
end
