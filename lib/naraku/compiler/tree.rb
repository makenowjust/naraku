# frozen_string_literal: true

module Naraku
  class Compiler
    # The tree of the parser (`Naraku::Parser#parse`), flattened for the parts
    # of the compiler translated to C (tools/lib/kikyo/README.md): its nodes in
    # pre-order, walked by their indices. The children of a node follow it,
    # each after the descendants of the one before, up to `subtree_end`: the
    # child of a quantifier, a group or a lookaround, the two branches of a
    # conditional (the second one if it is written), and the children of a
    # concatenation and of an alternation.
    class Tree # :nodoc:
      # A node of the tree.
      Node = Struct.new(
        :type, #: node_type
        # The index after the last of its descendants.
        :subtree_end, #: usize
        # The length of the string of a literal, in bytes.
        :buf_length, #: usize
        # The lower bound of a quantifier (`min`).
        :lower_bound, #: u32
        # The number of a capture, or of the group that a call reads (0 for
        # the whole pattern).
        :capture_num, #: u32
        # The groups that a back reference reads.
        :capture_nums, #: Array[u32]
        # Whether the set of a character class has the empty string (`\q{}`
        # under `(*string_escapes)`).
        :has_empty_string, #: bool
        # Whether a back reference or a condition reads the groups at a depth
        # of the calls (with a level).
        :has_depth, #: bool
        # The upper bound of a quantifier (`max`), `nil` if it has none.
        :upper_bound, #: u32?
        # The type of an assertion (`:begin_of_line` for the other nodes).
        :assertion_type #: assertion_type
      )

      # The nodes, in pre-order: the root is the first.
      attr_reader :nodes #: Array[Node]

      # The index of the node of each group by its number: the root for 0,
      # and the captures (`nodes.size` for a number of no capture).
      attr_reader :groups #: Array[usize]

      #: (Array[Node] nodes) -> void
      def initialize(nodes)
        @nodes = nodes
        num_groups = 1 #: usize
        nodes.each { num_groups = it.capture_num + 1 if it.type == :capture && it.capture_num >= num_groups }
        @groups = Array.new(num_groups, nodes.size)
        @groups[0] = 0
        nodes.each_with_index { |node, i| @groups[node.capture_num] = i if node.type == :capture }
      end

      # The tree of the root `root` of the parser, and the indices of its
      # nodes (by identity).
      #
      # @rbs skip
      def self.of(root)
        written = [] # the nodes of the parser, in pre-order
        stack = [root]
        until stack.empty?
          node = stack.pop
          written << node
          stack.concat(children_of(node).reverse)
        end
        indices = written.each_with_index.to_h.compare_by_identity
        nodes = written.map { node_of(it) }
        # The end of each subtree: that of its last child, or after itself.
        (written.size - 1).downto(0) do |i|
          last = children_of(written[i]).last
          nodes[i].subtree_end = last ? nodes[indices[last]].subtree_end : i + 1
        end
        [new(nodes), indices]
      end

      # @rbs skip
      def self.children_of(node) = [node[:child], node[:yes_child], node[:no_child], *node[:children]].compact

      # @rbs skip
      def self.node_of(node)
        capture_num =
          case node[:type]
          when :capture then node[:capture_num]
          when :call then node[:resolved_capture_num]
          else 0
          end
        Node.new(node[:type], 0, node[:type] == :literal ? node[:buf].bytesize : 0, node[:min] || 0, capture_num,
                 node[:type] == :back_ref ? node[:resolved_capture_nums] : [],
                 node[:type] == :char_class && empty_string_in?(node[:expr]), node[:has_depth] || false,
                 node[:max], node[:assertion_type] || :begin_of_line)
      end

      # Whether the set of the expression of a class has the empty string,
      # after the set operations. A complement has characters only.
      #
      # @rbs skip
      def self.empty_string_in?(expr)
        case expr[:type]
        when :string then expr[:children].empty?
        when :union then expr[:children].any? { empty_string_in?(it) }
        when :intersection then expr[:children].all? { empty_string_in?(it) }
        when :difference
          first, *rest = expr[:children]
          empty_string_in?(first) && rest.none? { empty_string_in?(it) }
        when :symmetric_difference then expr[:children].count { empty_string_in?(it) }.odd?
        else false
        end
      end
    end
  end
end
