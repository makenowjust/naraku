# frozen_string_literal: true

module Kagura
  # A pattern compiled for an encoding: the tree with its names resolved, and
  # the set of each node that reads one.
  CompiledPattern = Data.define(:enc, :tree, :sets, :node_sets) do
    def self.compile(parsed, enc)
      tree = NameResolver.new(enc).resolve(parsed)
      sets = CharSets.new(enc)
      node_sets = {}.compare_by_identity
      build_node_sets(tree, sets, node_sets)
      new(enc:, tree:, sets:, node_sets: node_sets.freeze)
    end

    # Made before a matching, for the errors of the sets.
    def self.build_node_sets(node, sets, node_sets)
      return if node.nil?

      case node.type
      when :string_prop then node_sets[node] = ClassSet.new(node, sets)
      when :char_prop, :char_class then node_sets[node] = (node.class_sets? ? ClassSet : CharClass).new(node, sets)
      when :char_type then node_sets[node] = CharClass.new(node, sets)
      end
      node.child_nodes.each { build_node_sets(it, sets, node_sets) }
    end
    private_class_method :build_node_sets

    def self.class_set?(node)
      case node.type
      when :string_prop then true
      when :char_prop, :char_class then node.class_sets?
      else false
      end
    end

    # Whether the characters the pattern reads as they are written are all of
    # ASCII. The sets given by names do not count.
    def ascii_only? = ascii_only_node?(tree)

    private

    def ascii_only_node?(node)
      return true if node.nil?

      case node.type
      when :literal then return false unless node.buf.b.bytes.all? { it < 0x80 }
      when :char_class then return false unless ascii_only_expr?(node.expr)
      end
      node.child_nodes.all? { ascii_only_node?(it) }
    end

    def ascii_only_expr?(expr)
      case expr.type
      when :code then expr.code < 0x80
      when :range then expr.end_code < 0x80
      when :string then expr.codes.all? { it < 0x80 }
      when :complement then ascii_only_expr?(expr.child)
      when :union, :intersection, :difference, :symmetric_difference then expr.children.all? { ascii_only_expr?(it) }
      else true
      end
    end
  end
end
