# frozen_string_literal: true

module Kagura
  # A pattern compiled for an encoding: the tree of the parser with its names
  # resolved in the encoding (see `NameResolver`), and the sets of characters
  # of the encoding (`CharSets`, and the set of each node that reads one, in
  # `node_sets`: a `ClassSet` under `(*class_sets)` and for a property of
  # strings, a `CharClass` otherwise).
  #
  # A pattern whose encoding is not fixed is compiled again for the encoding of
  # each string it is matched to.
  CompiledPattern = Data.define(:enc, :tree, :sets, :node_sets) do
    # Compiles the tree of the parser `parsed` for `enc`. An error of the
    # pattern in the encoding is a `PatternError`.
    def self.compile(parsed, enc)
      tree = NameResolver.new(enc).resolve(parsed)
      sets = CharSets.new(enc)
      node_sets = {}.compare_by_identity
      build_node_sets(tree, sets, node_sets)
      new(enc:, tree:, sets:, node_sets: node_sets.freeze)
    end

    # The sets of the nodes, made before a matching: a complement of a set
    # that may have strings is an error of the pattern.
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

    # Whether the set of `node` (a node that reads a character of a set) is a
    # `ClassSet`: under `(*class_sets)`, and for a property of strings.
    def self.class_set?(node)
      case node.type
      when :string_prop then true
      when :char_prop, :char_class then node.class_sets?
      else false
      end
    end

    # Whether the characters the pattern reads as they are written are all of
    # ASCII: the literals, and the characters, the ranges and the strings of
    # the classes. The sets given by names (the types of characters, the
    # properties) are those of the charset of the encoding.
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
