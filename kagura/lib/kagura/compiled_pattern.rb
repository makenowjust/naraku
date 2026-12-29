# frozen_string_literal: true

module Kagura
  CompiledPattern = Data.define(:enc, :tree, :sets, :node_sets, :targets) do
    def self.compile(parsed, enc)
      tree = NameResolver.new(enc).resolve(parsed)
      sets = CharSets.new(enc)
      node_sets = {}.compare_by_identity
      # Build the sets before matching, for their errors.
      targets = index_tree(tree) do |node|
        if %i[string_prop char_prop char_class char_type].include?(node.type)
          node_sets[node] = (class_set?(node) ? ClassSet : CharClass).new(node, sets)
        end
      end
      new(enc:, tree:, sets:, node_sets: node_sets.freeze, targets:)
    end

    def self.index_tree(tree)
      targets = { 0 => tree }
      pending = [tree]
      while (node = pending.pop)
        targets[node.capture_num] = node if node.type == :capture && node.capture_num.positive?
        yield node if block_given?
        node.child_nodes.reverse_each { pending << it }
      end
      targets.freeze
    end

    def self.class_set?(node)
      case node.type
      when :string_prop then true
      when :char_prop, :char_class then node.class_sets?
      else false
      end
    end

    # The sets given by names do not count.
    def ascii_only? = ascii_only_node?(tree)

    private

    def ascii_only_node?(node)
      return true if node.nil?

      case node.type
      when :literal then return false unless node.buf.b.ascii_only?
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
