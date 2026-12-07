# frozen_string_literal: true

module Naraku
  class Compiler
    # The tree of the parser, flattened: its nodes in pre-order, walked by
    # their indices. The children of a node follow it, each after the
    # descendants of the one before, up to `subtree_end`.
    #
    # The expressions of the character classes are flattened too, in an
    # array of their own (`exprs`), each in pre-order. A character type, a
    # property and a name of a character out of a class have an item of
    # their own there.
    #
    # `Tree.of` flattens the tree of the parser of Ruby, and `ink_tree_of`
    # in C that of C, into the same nodes.
    class Tree # :nodoc:
      Node = Struct.new(
        :type, #: C::node_type_t
        # The index after the last of its descendants.
        :subtree_end, #: usize
        :buf, #: String
        :lower_bound, #: u32
        # The number of a capture, or of the group that a call reads (0 for
        # the whole pattern).
        :capture_num, #: u32
        # The groups that a back reference or a condition reads.
        :capture_nums, #: Array[u32]
        # Whether the set of a character class has the empty string.
        :has_empty_string, #: bool
        # Whether a back reference or a condition reads the groups at a depth
        # of the calls (with a level).
        :has_depth, #: bool
        :upper_bound, #: u32?
        # The type of an assertion (`C::ASSERTION_TYPE_BEGIN_OF_LINE` for the
        # other nodes).
        :assertion_type, #: C::assertion_type_t
        # The index of the expression of a character class, a character type,
        # a property or a name of a character (in `exprs`).
        :expr, #: usize
        :ignore_case, #: bool
        :case_fold, #: C::case_fold_t
        :charset_mode, #: C::charset_mode_t
        :string_escapes, #: bool
        :class_sets, #: bool
        :allows_newline, #: bool
        :quantifier_type, #: C::quantifier_type_t
        # Whether `\b` and `\B` (and a character type) read the word
        # characters of ASCII only (under `a`).
        :is_ascii_only, #: bool
        :depth, #: i32
        :span_offset, #: usize
        :span_length #: usize
      )

      # An expression of a character class (`nk_class_expr_t`), or the item of
      # a character type or a property out of a class.
      ClassExpr = Struct.new(
        :type, #: C::class_expr_type_t
        # The index after the last of its descendants.
        :subtree_end, #: usize
        :code, #: u32
        :is_positive, #: bool
        :is_ascii_only, #: bool
        :char_type, #: C::char_type_t
        :posix_class, #: C::posix_char_class_t
        # The name of a property or of a character, as it is written.
        :name, #: String
        :name_offset, #: usize
        :name_length, #: usize
        :span_offset, #: usize
        :span_length #: usize
      )

      attr_reader :nodes #: Array[Node]

      attr_reader :exprs #: Array[ClassExpr]

      # The index of the node of each group by its number: the root for 0,
      # and `nodes.size` for a number of no capture.
      attr_reader :groups #: Array[usize]

      #: (Array[Node] nodes, Array[ClassExpr] exprs) -> void
      def initialize(nodes, exprs)
        @nodes = nodes
        @exprs = exprs
        num_groups = 1 #: usize
        nodes.each { num_groups = it.capture_num + 1 if it.type == C::NODE_TYPE_CAPTURE && it.capture_num >= num_groups }
        @groups = Array.new(num_groups, nodes.size)
        @groups[0] = 0
        nodes.each_with_index { |node, i| @groups[node.capture_num] = i if node.type == C::NODE_TYPE_CAPTURE }
      end

      #: (usize index) -> bool
      def sets_groups?(index)
        i = index
        while i < @nodes[index].subtree_end
          node = @nodes[i]
          return true if node.type == C::NODE_TYPE_CALL || (node.type == C::NODE_TYPE_CAPTURE && node.capture_num.positive?)

          i += 1
        end
        false
      end

      #: () -> bool
      def reads_levels? = @nodes.any? { (it.type == C::NODE_TYPE_BACK_REF || it.type == C::NODE_TYPE_CONDITIONAL) && it.has_depth } # rubocop:disable Style/MultipleComparison

      #: (usize index) -> bool
      def keep_reachable?(index)
        called = Array.new(@groups.size, false)
        pending = [index] #: Array[usize]
        until pending.empty?
          root = pending.pop
          i = root
          while i < @nodes[root].subtree_end
            node = @nodes[i]
            return true if node.type == C::NODE_TYPE_KEEP

            if node.type == C::NODE_TYPE_CALL && !called[node.capture_num]
              called[node.capture_num] = true
              pending << @groups[node.capture_num]
            end
            i += 1
          end
        end
        false
      end

      # The tree, and the indices of the nodes of the parser by identity.
      #
      # @rbs skip
      def self.of(root)
        written = []
        stack = [root]
        until stack.empty?
          node = stack.pop
          written << node
          stack.concat(node.child_nodes.reverse)
        end
        indices = written.each_with_index.to_h.compare_by_identity
        exprs = []
        nodes = written.map { node_of(it, exprs) }
        (written.size - 1).downto(0) do |i|
          last = written[i].child_nodes.last
          nodes[i].subtree_end = last ? nodes[indices[last]].subtree_end : i + 1
        end
        [new(nodes, exprs), indices]
      end

      # @rbs skip
      def self.member(written, name) = written.class.members.include?(name) ? written.public_send(name) : nil

      # @rbs skip
      def self.c_value(prefix, symbol) = C.const_get(:"#{prefix}_#{symbol.upcase}")

      # @rbs skip
      def self.node_of(node, exprs)
        type = node.type
        capture_num =
          case type
          when :capture then node.capture_num
          when :call then node.resolved_capture_num
          else 0
          end
        expr =
          case type
          when :char_class then add_exprs(node.expr, exprs)
          when :char_type, :char_prop, :char_name then add_exprs(node, exprs)
          else 0
          end
        Node.new(c_value(:NODE_TYPE, type), 0, type == :literal ? node.buf : ''.b, member(node, :min) || 0, capture_num,
                 member(node, :resolved_capture_nums) || [], type == :char_class && empty_string_in?(node.expr),
                 member(node, :has_depth?) || false, member(node, :max),
                 c_value(:ASSERTION_TYPE, member(node, :assertion_type) || :begin_of_line), expr,
                 member(node, :ignore_case?) || false, (member(node, :case_fold) || CaseFold::DEFAULT).to_ext,
                 c_value(:CHARSET, member(node, :charset_mode) || :compat), member(node, :string_escapes?) || false,
                 member(node, :class_sets?) || false, member(node, :allows_newline?) || false,
                 c_value(:QUANTIFIER_TYPE, member(node, :quantifier_type) || :greedy),
                 member(node, :ascii_only?) || false, member(node, :depth) || 0, node.span_offset, node.span_length)
      end

      # Adds the expression `root` to `exprs` in pre-order, and returns its
      # index.
      #
      # @rbs skip
      def self.add_exprs(root, exprs)
        start = exprs.size
        counts = []
        stack = [root]
        until stack.empty?
          expr = stack.pop
          children = expr_children_of(expr)
          exprs << ClassExpr.new(c_value(:CLASS_EXPR, expr.type), 0, member(expr, :code) || 0,
                                 member(expr, :positive?) != false, member(expr, :ascii_only?) || false,
                                 c_value(:CHAR_TYPE, member(expr, :char_type) || :word),
                                 c_value(:POSIX_CHAR_CLASS, member(expr, :posix_class) || :alnum), member(expr, :name) || '',
                                 member(expr, :name_offset) || 0, member(expr, :name_length) || 0,
                                 expr.span_offset, expr.span_length)
          counts << children.size
          stack.concat(children.reverse)
        end
        (exprs.size - 1).downto(start) do |i|
          child = i + 1
          counts[i - start].times { child = exprs[child].subtree_end }
          exprs[i].subtree_end = child
        end
        start
      end

      # @rbs skip
      def self.expr_children_of(expr)
        return [] if expr.is_a?(Naraku::Node)
        return expr.child_exprs unless expr.is_a?(Naraku::ClassExpr::Range)

        [
          range_end(expr.begin_code, expr.begin_name, expr.begin_name_offset, expr.begin_name_length),
          range_end(expr.end_code, expr.end_name, expr.end_name_offset, expr.end_name_length),
        ]
      end

      # @rbs skip
      def self.range_end(code, name, name_offset, name_length)
        return Naraku::ClassExpr::Code.new(span_offset: 0, span_length: 0, code:) unless name

        Naraku::ClassExpr::CharName.new(span_offset: 0, span_length: 0, name:, name_offset:, name_length:)
      end

      # A complement has characters only.
      #
      # @rbs skip
      def self.empty_string_in?(expr)
        case expr.type
        when :string then expr.children.empty?
        when :union then expr.children.any? { empty_string_in?(it) }
        when :intersection then expr.children.all? { empty_string_in?(it) }
        when :difference
          first, *rest = expr.children
          empty_string_in?(first) && rest.none? { empty_string_in?(it) }
        when :symmetric_difference then expr.children.count { empty_string_in?(it) }.odd?
        else false
        end
      end
    end
  end
end
