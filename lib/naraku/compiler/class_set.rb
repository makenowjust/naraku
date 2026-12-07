# frozen_string_literal: true

module Naraku
  class Compiler
    # A set of characters and sequences of characters under `(*class_sets)`:
    # a character class, or a property (`\p{...}`, `\P{...}`, also of
    # strings, as `\p{RGI_Emoji}`) out of a class.
    #
    # Under `i`, each item is closed by the case folding before the set
    # operations: an item has every character and every sequence whose case
    # folding is the case folding of one of its members, the items defined as
    # ASCII as the others. The sets are then sets of the case foldings (the
    # keys), and the operations work on the keys. Without `i`, the key of a
    # character or a sequence is itself.
    #
    # The set reads a character (`singles`), a sequence of two or more
    # characters, or the empty string (`\q{}` under `(*string_escapes)`),
    # whose key is one of `sequences`. A complement of a set that may have a
    # sequence, or the empty string, is an error of the pattern, at the span
    # of the complement.
    #
    # The set is made from the parts of its expression, which `Reader` reads
    # from the tree; both are translated to C (kikyo/README.md).
    class ClassSet # :nodoc:
      # @rbs!
      #   # The kinds of the nodes of an expression: the items made sets
      #   # (`:ranges`, the codes as written, and `:strings`, the keys of the
      #   # strings) and the operations on their children.
      #   type kind = :ranges | :strings | :union | :intersection | :difference | :symmetric_difference | :complement

      # A node of the expression of a set. The nodes are in pre-order: the
      # children of a node follow it, each after the descendants of the one
      # before, up to `subtree_end`. A complement has a child; the others
      # operations have two or more, and `:difference` takes the others from
      # the first.
      Node = Struct.new(
        :kind, #: kind
        # The index after the last of its descendants.
        :subtree_end, #: usize
        # The codes of `:ranges`, as code ranges.
        :ranges, #: Array[C::range]
        # The indices of the keys of `:strings`.
        :keys, #: Array[usize]
        # The span of a complement in the pattern.
        :span_offset, #: usize
        :span_length #: usize
      )

      # A key (the case folding of a character or a sequence under `i`, or
      # the character or the sequence itself), with the characters whose key
      # it is.
      Key = Struct.new(
        :codes, #: Array[u32]
        :chars #: Array[u32]
      )

      # @rbs @nodes: Array[Node]
      # @rbs @keys: Array[Key]
      # @rbs @fold_classes: Array[Array[u32]]
      # @rbs @ignore_case: bool
      # @rbs @parents: Array[usize]
      # @rbs @num_children: Array[usize]
      # @rbs @strings_of_keys: Array[Array[usize]]
      # @rbs @ranges_nodes: Array[usize]

      # The characters the set reads, as code ranges.
      attr_reader :singles #: Array[C::range]

      # The keys of two codes or more of the sequences the set reads, the
      # longer first, then the key of the empty string (no codes) if the set
      # has it.
      attr_reader :sequences #: Array[Array[u32]]

      # The set of a node (a character class, or a property out of a class:
      # the node `i` of `tree`). An error of the pattern in it is a
      # `PatternError`.
      #
      #: (Tree tree, usize i, Names names, CharSets char_sets, CaseFolds folds) -> ClassSet
      def self.of_node(tree, i, names, char_sets, folds)
        reader = Reader.new(tree, i, names, char_sets, folds)
        ClassSet.new(reader.nodes, reader.keys, reader.fold_classes, reader.ignore_case)
      end

      # The set of the expression `nodes` (with the keys of its strings, and of
      # the sequences under the full case folding, `keys`), under `i` if
      # `ignore_case`, where `fold_classes` are the classes of the case
      # folding (`CaseFolds#classes`).
      #
      #: (Array[Node] nodes, Array[Key] keys, Array[Array[u32]] fold_classes, bool ignore_case) -> void
      def initialize(nodes, keys, fold_classes, ignore_case)
        @nodes = nodes
        @keys = keys
        @fold_classes = fold_classes
        @ignore_case = ignore_case
        @sequences = []
        evaluate
      end

      private

      # Checks the complements, and makes the characters and the sequences of
      # the set. The keys of two codes or more, and the key of the empty
      # string, are the keys that a sequence may have and the set may have:
      # those of the strings written in the set, and, under the full case
      # folding, those of the characters whose case folding is two codes or
      # more. A key of one code is of a character.
      #
      # A complement of a set that has a sequence of characters (a string
      # written in it, or, under `i`, a sequence whose case folding is the
      # case folding of a character of it, as `ss` of `ß`), or the empty
      # string, is an error of the pattern, at the first such complement.
      #
      #: () -> void
      def evaluate
        index_nodes
        members = Array.new(@nodes.size, false)
        counts = Array.new(@nodes.size, 0) #: Array[usize]
        visited = Array.new(@nodes.size, false)
        found = [] #: Array[usize]
        error_at = @nodes.size
        @keys.each_with_index do |key, k|
          next if key.codes.size == 1

          marked = mark_members(k, members, counts, visited)
          found << k if members[0]
          # The nodes marked are in their order: each is cleared after its
          # parent reads it.
          marked.each do |i|
            error_at = i if i < error_at && @nodes[i].kind == :complement && members[i + 1]
            members[i] = false
            counts[i] = 0
          end
        end
        if error_at < @nodes.size
          node = @nodes[error_at]
          raise PatternError.new(C::ERR_COMPLEMENT_OF_STRINGS, node.span_offset, node.span_length)
        end

        @singles = singles_of_nodes
        # The longer first, and in their order for the same length (the empty
        # string last).
        found.sort_by! { |k| [-@keys[k].codes.size, k] }
        found.each { @sequences << @keys[it].codes }
      end

      # The parent and the number of the children of each node, the nodes of
      # the strings that have each key, and the nodes of the ranges.
      #
      #: () -> void
      def index_nodes
        @parents = Array.new(@nodes.size, 0)
        @num_children = Array.new(@nodes.size, 0)
        @strings_of_keys = []
        @keys.size.times { @strings_of_keys << [] }
        @ranges_nodes = []
        @nodes.each_with_index do |node, i|
          child = i + 1
          while child < node.subtree_end
            @parents[child] = i
            @num_children[i] += 1
            child = @nodes[child].subtree_end
          end
          @ranges_nodes << i if node.kind == :ranges
          keys = node.keys
          keys.each { @strings_of_keys[it] << i } if node.kind == :strings
        end
      end

      # Marks the nodes that have the sequence of the key `k` (`members`, with
      # the number of the children of each that do, `counts`), and gives the
      # nodes marked: the items that have it, and the nodes above them, the
      # only ones that may (an operation has a child or more). A complement
      # does not read a sequence. `visited` is false for each node before and
      # after.
      #
      #: (usize k, Array[bool] members, Array[usize] counts, Array[bool] visited) -> Array[usize]
      def mark_members(k, members, counts, visited)
        marked = [] #: Array[usize]
        @strings_of_keys[k].each { mark_up(it, marked, visited) }
        chars = @keys[k].chars
        unless chars.empty?
          @ranges_nodes.each { mark_up(it, marked, visited) if chars_in?(chars, @nodes[it].ranges) }
        end
        # In the order of the nodes; the children (after their parents) are
        # marked first.
        order = marked.sort
        j = order.size
        while j.positive?
          j -= 1
          i = order[j]
          visited[i] = false
          count = counts[i]
          members[i] =
            case @nodes[i].kind
            when :ranges, :strings then true
            when :union then count.positive?
            when :intersection then count == @num_children[i]
            when :difference then members[i + 1] && count == 1
            when :symmetric_difference then count.odd?
            when :complement then false
            end
          member = members[i]
          counts[@parents[i]] += 1 if member && i.positive?
        end
        order
      end

      # Adds the node `i` and those above it to `marked`, up to one visited.
      #
      #: (usize i, Array[usize] marked, Array[bool] visited) -> void
      def mark_up(i, marked, visited)
        node = i
        until visited[node]
          visited[node] = true
          marked << node
          break if node.zero?

          node = @parents[node]
        end
      end

      # Whether one of the characters `chars` is in `ranges`.
      #
      #: (Array[u32] chars, Array[C::range] ranges) -> bool
      def chars_in?(chars, ranges) = chars.any? { CodeRanges.include?(ranges, it) }

      # The characters of the expression: the characters whose key is in it.
      # Under `i`, each item has the characters whose keys are those of its
      # members (it is closed), and so has each set made from them. The nodes
      # are made from the last, after their children.
      #
      #: () -> Array[C::range]
      def singles_of_nodes
        results = Array.new(@nodes.size, []) #: Array[Array[C::range]]
        i = @nodes.size
        while i.positive?
          i -= 1
          node = @nodes[i]
          results[i] =
            case node.kind
            when :ranges then @ignore_case ? close(node.ranges) : node.ranges
            when :strings then chars_of_keys(node.keys)
            when :complement then CodeRanges.complement(results[i + 1])
            else combine(i, results)
            end
        end
        results[0]
      end

      # The characters of the operation of the node `i` on the characters of
      # its children.
      #
      #: (usize i, Array[Array[C::range]] results) -> Array[C::range]
      def combine(i, results)
        kind = @nodes[i].kind
        return union_of_children(i, results) if kind == :union

        result = results[i + 1]
        child = @nodes[i + 1].subtree_end
        while child < @nodes[i].subtree_end
          other = results[child]
          result =
            case kind
            when :intersection then CodeRanges.intersection(result, other)
            when :difference then CodeRanges.difference(result, other)
            else CodeRanges.union(CodeRanges.difference(result, other), CodeRanges.difference(other, result))
            end
          child = @nodes[child].subtree_end
        end
        result
      end

      # The characters of the union `i`, of the ranges of all its children at
      # once: one by one, each would copy those before it. The ranges are
      # added to a new array, not to those of a child (which may be those of
      # the encoding, read in place).
      #
      #: (usize i, Array[Array[C::range]] results) -> Array[C::range]
      def union_of_children(i, results)
        union = [] #: Array[C::range]
        child = i + 1
        while child < @nodes[i].subtree_end
          results[child].each { union << it }
          child = @nodes[child].subtree_end
        end
        CodeRanges.normalize(union)
      end

      # The characters whose keys are `keys`.
      #
      #: (Array[usize] keys) -> Array[C::range]
      def chars_of_keys(keys)
        ranges = [] #: Array[C::range]
        keys.each do |k|
          @keys[k].chars.each { ranges << (it..it) }
        end
        CodeRanges.normalize(ranges)
      end

      # The characters whose key is that of a character of `ranges`.
      #
      #: (Array[C::range] ranges) -> Array[C::range]
      def close(ranges)
        added = [] #: Array[C::range]
        @fold_classes.each do |codes|
          next unless chars_in?(codes, ranges)

          codes.each { added << (it..it) }
        end
        CodeRanges.union(ranges, added)
      end

      # The parts of a set as the parser writes it: the expression (in
      # pre-order), the keys and the case folding. It reads a node of the tree
      # and its expression (`Tree`), and takes the names and the case foldings
      # from the encoding.
      class Reader
        # @rbs!
        #   # An operation whose children are being added: the index after the
        #   # expression of the class that it is made from, and the index of
        #   # its node.
        #   %a{fields: expr_end node}
        #   type operation = [usize, usize]

        # @rbs @tree: Tree
        # @rbs @names: Names
        # @rbs @char_sets: CharSets
        # @rbs @folds: CaseFolds
        # @rbs @mode: C::charset_mode_t
        # @rbs @case_fold: C::case_fold_t
        # @rbs @string_escapes: bool
        # @rbs @key_indices: Hash[Array[u32], usize]

        # The nodes of the expression, in pre-order.
        attr_reader :nodes #: Array[Node]

        # The keys of the strings, and of the sequences under the full case
        # folding.
        attr_reader :keys #: Array[Key]

        # The classes of the case folding under `i` (none otherwise).
        attr_reader :fold_classes #: Array[Array[u32]]

        # Whether the set is under `i`.
        attr_reader :ignore_case #: bool

        # The parts of the set of the node `i` of `tree` (a character class, or
        # a property out of a class).
        #
        #: (Tree tree, usize i, Names names, CharSets char_sets, CaseFolds folds) -> void
        def initialize(tree, i, names, char_sets, folds)
          node = tree.nodes[i]
          @tree = tree
          @names = names
          @char_sets = char_sets
          @folds = folds
          @mode = node.charset_mode
          @case_fold = node.case_fold
          @string_escapes = node.string_escapes
          @ignore_case = node.ignore_case
          @nodes = []
          @keys = []
          @key_indices = {}
          case node.type
          when C::NODE_TYPE_CHAR_CLASS, C::NODE_TYPE_CHAR_PROP then expression(node.expr)
          else raise ArgumentError, "not a set: #{node.type}"
          end
          add_multi_folds
          @fold_classes = @ignore_case ? @folds.classes(@case_fold, @mode) : []
        end

        private

        # Adds the nodes of the expression `root`, in its order: the items
        # made sets, `:ranges` (the codes as written) or `:strings` (the keys
        # of arrays of codes), the negated items made complements of the
        # positive ones, and the operations, whose children follow them.
        #
        #: (usize root) -> void
        def expression(root)
          exprs = @tree.exprs
          stop = exprs[root].subtree_end
          operations = [] #: Array[operation]
          e = root
          while e < stop
            close_operations(operations, e)
            expr = exprs[e]
            case expr.type
            when C::CLASS_EXPR_COMPLEMENT, C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION, C::CLASS_EXPR_DIFFERENCE,
                 C::CLASS_EXPR_SYMMETRIC_DIFFERENCE
              operations << [expr.subtree_end, operation(expr)]
              e += 1
            when C::CLASS_EXPR_CHAR_TYPE, C::CLASS_EXPR_POSIX_CLASS, C::CLASS_EXPR_CHAR_PROP
              # A negated item is the complement of the positive one.
              if expr.is_positive
                item(e)
              else
                complement = add_node(:complement, [], [], expr.span_offset, expr.span_length)
                item(e)
                @nodes[complement].subtree_end = @nodes.size
              end
              e = expr.subtree_end
            else
              item(e)
              e = expr.subtree_end
            end
          end
          close_operations(operations, stop)
        end

        # Ends the operations whose expressions end at `e`: their nodes are
        # followed by those of their children.
        #
        #: (Array[operation] operations, usize e) -> void
        def close_operations(operations, e)
          until operations.empty? || operations.last[0] > e
            @nodes[operations.last[1]].subtree_end = @nodes.size
            operations.pop
          end
        end

        # Adds the node of the operation of `expr`, and returns its index. A
        # complement has its span.
        #
        #: (Tree::ClassExpr expr) -> usize
        def operation(expr)
          case expr.type
          when C::CLASS_EXPR_COMPLEMENT then add_node(:complement, [], [], expr.span_offset, expr.span_length)
          when C::CLASS_EXPR_UNION then add_node(:union, [], [], 0, 0)
          when C::CLASS_EXPR_INTERSECTION then add_node(:intersection, [], [], 0, 0)
          when C::CLASS_EXPR_DIFFERENCE then add_node(:difference, [], [], 0, 0)
          else add_node(:symmetric_difference, [], [], 0, 0)
          end
        end

        # Adds the node of an item (the expression `e`), as positive.
        #
        #: (usize e) -> void
        def item(e)
          expr = @tree.exprs[e]
          case expr.type
          when C::CLASS_EXPR_CODE then add_node(:ranges, [expr.code..expr.code], [], 0, 0)
          when C::CLASS_EXPR_RANGE then add_node(:ranges, @char_sets.range(@tree, e, @mode, @string_escapes), [], 0, 0)
          when C::CLASS_EXPR_CHAR_TYPE, C::CLASS_EXPR_POSIX_CLASS
            add_node(:ranges, @char_sets.named(@tree, e, true, @mode), [], 0, 0)
          when C::CLASS_EXPR_CHAR_PROP
            prop_kind, number = @names.prop(expr.name, expr.name_offset, expr.name_length, @mode, true, @string_escapes)
            if prop_kind == C::PROP_NAME_CHAR
              add_node(:ranges, @char_sets.prop(number, @mode), [], 0, 0)
            else
              strings(@char_sets.string_prop(number, @mode))
            end
          when C::CLASS_EXPR_CHAR_NAME
            name_kind, codes = @names.char_name(expr.name, expr.name_offset, expr.name_length, @mode, @string_escapes)
            name_kind == C::CHAR_NAME_CHAR ? add_node(:ranges, [codes[0]..codes[0]], [], 0, 0) : strings([codes])
          when C::CLASS_EXPR_STRING then strings([string_codes(e)])
          else raise NotImplementedError, "class item #{expr.type}"
          end
        end

        # The codes of a string item (the expression `e`), a name in it giving
        # all the characters it names.
        #
        #: (usize e) -> Array[u32]
        def string_codes(e)
          codes = [] #: Array[u32]
          child = e + 1
          while child < @tree.exprs[e].subtree_end
            expr = @tree.exprs[child]
            if expr.type == C::CLASS_EXPR_CODE
              codes << expr.code
            else
              @names.char_name(expr.name, expr.name_offset, expr.name_length, @mode, @string_escapes)[1].each { codes << it }
            end
            child = expr.subtree_end
          end
          codes
        end

        # Adds the node of the strings `list` (arrays of codes), by their keys.
        #
        #: (Array[Array[u32]] list) -> usize
        def strings(list)
          keys = [] #: Array[usize]
          list.each { keys << key_index(key(it)) } # rubocop:disable Style/MapIntoArray
          add_node(:strings, [], keys.uniq, 0, 0)
        end

        #: (kind kind, Array[C::range] ranges, Array[usize] keys, usize span_offset, usize span_length) -> usize
        def add_node(kind, ranges, keys, span_offset, span_length)
          @nodes << Node.new(kind, @nodes.size + 1, ranges, keys, span_offset, span_length)
          @nodes.size - 1
        end

        # Under the full case folding, the keys of the characters whose case
        # folding is two codes or more.
        #
        #: () -> void
        def add_multi_folds
          return unless @ignore_case && @case_fold[:kind] != C::CASE_FOLD_SIMPLE

          @folds.multi_folds(@case_fold, @mode).each_value { key_index(it) }
        end

        # The index of the key `codes`, added with its characters.
        #
        #: (Array[u32] codes) -> usize
        def key_index(codes)
          k = (@key_indices[codes] ||= @keys.size)
          @keys << Key.new(codes, chars_of(codes)) if k == @keys.size
          k
        end

        # The key of a character or a sequence of characters (`codes`).
        #
        #: (Array[u32] codes) -> Array[u32]
        def key(codes)
          return codes unless @ignore_case

          folded = [] #: Array[u32]
          codes.each { |code| @folds.fold(code, @case_fold, @mode).each { folded << it } }
          folded
        end

        # The characters whose key is `k` (none for the empty string).
        #
        #: (Array[u32] k) -> Array[u32]
        def chars_of(k)
          return [] if k.empty?
          return k.size == 1 ? [k[0]] : [] unless @ignore_case

          @folds.folding_to(k, @case_fold, @mode)
        end
      end
    end
  end
end
