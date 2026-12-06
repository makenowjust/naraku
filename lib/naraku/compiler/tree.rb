# frozen_string_literal: true

module Naraku
  class Compiler
    # The tree of the parser (`Naraku::ParseResult#tree`), flattened for the
    # parts of the compiler translated to C (kikyo/README.md): its nodes in
    # pre-order, walked by their indices. The children of a node follow it,
    # each after the descendants of the one before, up to `subtree_end`: the
    # child of a quantifier, a group or a lookaround, the two branches of a
    # conditional (the second one if it is written), and the children of a
    # concatenation and of an alternation.
    #
    # The expressions of the character classes are flattened too, in an
    # array of their own (`exprs`), each in pre-order as the nodes are: the
    # children of an operation, a string of its characters (the codes and the
    # names), and a range of its two ends (a code, or the name of `\N{...}`).
    # A node that reads one character of a set has the index of its
    # expression: that of a class, or, for a character type and a property out
    # of a class, the item of its own; and so has a name of a character out of
    # a class (`\N{...}`), whose item has the name.
    #
    # `Tree.of` flattens the tree of the parser as the Ruby has it
    # (`Naraku::Node`), and the C flattens the tree of the parser of C
    # (`nk_node_t`, `ink_tree_of` of src/compiler/tree_of.c) into the same
    # nodes.
    class Tree # :nodoc:
      # A node of the tree.
      Node = Struct.new(
        :type, #: C::node_type_t
        # The index after the last of its descendants.
        :subtree_end, #: usize
        # The string of a literal, as its bytes.
        :buf, #: String
        # The lower bound of a quantifier (`min`).
        :lower_bound, #: u32
        # The number of a capture, or of the group that a call reads (0 for
        # the whole pattern).
        :capture_num, #: u32
        # The groups that a back reference or a condition reads.
        :capture_nums, #: Array[u32]
        # Whether the set of a character class has the empty string (`\q{}`
        # under `(*string_escapes)`).
        :has_empty_string, #: bool
        # Whether a back reference or a condition reads the groups at a depth
        # of the calls (with a level).
        :has_depth, #: bool
        # The upper bound of a quantifier (`max`), `nil` if it has none.
        :upper_bound, #: u32?
        # The type of an assertion (`C::ASSERTION_TYPE_BEGIN_OF_LINE` for the
        # other nodes).
        :assertion_type, #: C::assertion_type_t
        # The index of the expression of a character class, a character type,
        # a property or a name of a character (in `exprs`).
        :expr, #: usize
        # How a node that reads characters reads them: under `i`, by a case
        # folding, in the charset of a mode.
        :ignore_case, #: bool
        :case_fold, #: C::case_fold_t
        :charset_mode, #: C::charset_mode_t
        # Whether a class or a property is under `(*string_escapes)`.
        :string_escapes, #: bool
        # Whether a class or a property is under `(*class_sets)`.
        :class_sets, #: bool
        # Whether `.` reads a newline (under `m`).
        :allows_newline, #: bool
        # The kind of a quantifier: greedy, reluctant or possessive.
        :quantifier_type, #: C::quantifier_type_t
        # Whether `\b` and `\B` (and a character type) read the word
        # characters of ASCII only (under `a`).
        :is_ascii_only, #: bool
        # The level of a back reference or a condition with one
        # (`has_depth`), 0 for the other nodes.
        :depth, #: i32
        # The span of the node in the pattern.
        :span_offset, #: usize
        :span_length #: usize
      )

      # An expression of a character class (`nk_class_expr_t`), or the item of
      # a character type or a property out of a class.
      ClassExpr = Struct.new(
        :type, #: C::class_expr_type_t
        # The index after the last of its descendants.
        :subtree_end, #: usize
        # The code of a character (`C::CLASS_EXPR_CODE`).
        :code, #: u32
        # Whether a character type, a POSIX bracket or a property is not
        # negated (`\W`, `[:^alpha:]` and `\P{...}` are).
        :is_positive, #: bool
        # Whether a character type or a POSIX bracket is of ASCII only.
        :is_ascii_only, #: bool
        :char_type, #: C::char_type_t
        :posix_class, #: C::posix_char_class_t
        # The name of a property or of a character (`\p{...}`, `\N{...}`), as
        # it is written, and its span in the pattern.
        :name, #: String
        :name_offset, #: usize
        :name_length, #: usize
        # The span of the expression in the pattern.
        :span_offset, #: usize
        :span_length #: usize
      )

      # The nodes, in pre-order: the root is the first.
      attr_reader :nodes #: Array[Node]

      # The expressions of the character classes, each in pre-order.
      attr_reader :exprs #: Array[ClassExpr]

      # The index of the node of each group by its number: the root for 0,
      # and the captures (`nodes.size` for a number of no capture).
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

      # Whether the matching of the node at `index` may set a group: it has a
      # group, or a call.
      #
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

      # Whether a back reference or a condition has a level: it reads the
      # groups at a depth of the calls from the current one, which changes
      # with the number of the calls that the matching is in.
      #
      #: () -> bool
      def reads_levels? = @nodes.any? { (it.type == C::NODE_TYPE_BACK_REF || it.type == C::NODE_TYPE_CONDITIONAL) && it.has_depth } # rubocop:disable Style/MultipleComparison

      # Whether `\K` is in the node at `index`, or in a group that a call in
      # it reaches.
      #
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

      # The tree of the root `root` of the parser (a `Naraku::Node`), and the
      # indices of its nodes (by identity). The values of the enumerations of
      # the parser (Symbols) are those of `Naraku::C` (Integers).
      #
      # @rbs skip
      def self.of(root)
        written = [] # the nodes of the parser, in pre-order
        stack = [root]
        until stack.empty?
          node = stack.pop
          written << node
          stack.concat(node.child_nodes.reverse)
        end
        indices = written.each_with_index.to_h.compare_by_identity
        exprs = []
        nodes = written.map { node_of(it, exprs) }
        # The end of each subtree: that of its last child, or after itself.
        (written.size - 1).downto(0) do |i|
          last = written[i].child_nodes.last
          nodes[i].subtree_end = last ? nodes[indices[last]].subtree_end : i + 1
        end
        [new(nodes, exprs), indices]
      end

      # The member `name` of a node or an expression of the parser, or `nil`
      # for one whose class does not have it.
      #
      # @rbs skip
      def self.member(written, name) = written.class.members.include?(name) ? written.public_send(name) : nil

      # The value of `Naraku::C` of the Symbol `symbol` of an enumeration of the
      # parser whose constants begin with `prefix` (`:literal` of
      # `NODE_TYPE` is `C::NODE_TYPE_LITERAL`).
      #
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
                 member(node, :has_depth) || false, member(node, :max),
                 c_value(:ASSERTION_TYPE, member(node, :assertion_type) || :begin_of_line), expr,
                 member(node, :ignore_case) || false, (member(node, :case_fold) || CaseFold::DEFAULT).to_ext,
                 c_value(:CHARSET, member(node, :charset_mode) || :compat), member(node, :string_escapes) || false,
                 member(node, :class_sets) || false, member(node, :allows_newline) || false,
                 c_value(:QUANTIFIER_TYPE, member(node, :quantifier_type) || :greedy),
                 member(node, :is_ascii_only) || false, member(node, :depth) || 0, node.span_offset, node.span_length)
      end

      # Adds the expression `root` of a class (or a character type, a
      # property or a name of a character, as an item) to `exprs` in
      # pre-order, and returns its index.
      #
      # @rbs skip
      def self.add_exprs(root, exprs)
        start = exprs.size
        counts = [] # the number of the children of each
        stack = [root]
        until stack.empty?
          expr = stack.pop
          children = expr_children_of(expr)
          exprs << ClassExpr.new(c_value(:CLASS_EXPR, expr.type), 0, member(expr, :code) || 0,
                                 member(expr, :is_positive) != false, member(expr, :is_ascii_only) || false,
                                 c_value(:CHAR_TYPE, member(expr, :char_type) || :word),
                                 c_value(:POSIX_CHAR_CLASS, member(expr, :posix_class) || :alnum), member(expr, :name) || '',
                                 member(expr, :name_offset) || 0, member(expr, :name_length) || 0,
                                 expr.span_offset, expr.span_length)
          counts << children.size
          stack.concat(children.reverse)
        end
        # The end of each subtree: that of its last child, or after itself.
        (exprs.size - 1).downto(start) do |i|
          child = i + 1
          counts[i - start].times { child = exprs[child].subtree_end }
          exprs[i].subtree_end = child
        end
        start
      end

      # The children of an expression of a class: those of an operation and
      # of a string, and the ends of a range (a code, or a name, without a
      # span of its own). A node as an item has none.
      #
      # @rbs skip
      def self.expr_children_of(expr)
        return [] if expr.is_a?(Naraku::Node)
        return expr.child_exprs unless expr.is_a?(Naraku::ClassExpr::Range)

        [
          range_end(expr.begin_code, expr.begin_name, expr.begin_name_offset, expr.begin_name_length),
          range_end(expr.end_code, expr.end_name, expr.end_name_offset, expr.end_name_length),
        ]
      end

      # An end of a range of a class: a code, or a name of `\N{...}`.
      #
      # @rbs skip
      def self.range_end(code, name, name_offset, name_length)
        return Naraku::ClassExpr::Code.new(span_offset: 0, span_length: 0, code:) unless name

        Naraku::ClassExpr::CharName.new(span_offset: 0, span_length: 0, name:, name_offset:, name_length:)
      end

      # Whether the set of the expression of a class has the empty string,
      # after the set operations. A complement has characters only.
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
