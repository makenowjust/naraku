# frozen_string_literal: true

module Naraku
  class Compiler
    # A set of characters and sequences of characters under `(*class_sets)`.
    # Under `i`, each item is closed by the case folding before the set
    # operations, which work on the case foldings (the keys).
    # @nodoc
    class ClassSet
      # @rbs!
      #   # `:ranges` are the codes as written, and `:strings` the keys.
      #   type kind = :ranges | :strings | :union | :intersection | :difference | :symmetric_difference | :complement

      # In pre-order as `Runtime::flat_node_t`.
      Node = Struct.new(
        :kind, #: kind
        :subtree_end, #: usize
        :ranges, #: Array[C::code_range]
        :keys, #: Array[usize]
        :span_offset, #: usize
        :span_length #: usize
      )

      Key = Struct.new(
        :codes, #: Array[u32]
        :chars #: Array[u32]
      )

      # @rbs @nodes: Array[Node]
      # @rbs @keys: Array[Key]
      # @rbs @fold_classes: Array[u32]
      # @rbs @fold_members: Array[u32]
      # @rbs @ignore_case: bool
      # @rbs @parents: Array[usize]
      # @rbs @num_children: Array[usize]
      # @rbs @strings_of_keys: Array[Array[usize]]
      # @rbs @ranges_nodes: Array[usize]

      attr_reader :singles #: Array[C::code_range]

      # Of two codes or more, the longer first, then the empty one if the set
      # has it.
      attr_reader :sequences #: Array[Array[u32]]

      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, usize i, Names names,
      #   CharSets char_sets, CaseFolds folds) -> ClassSet
      def self.of_node(nodes, exprs, i, names, char_sets, folds)
        reader = Reader.new(nodes, exprs, i, names, char_sets, folds)
        ClassSet.new(reader.nodes, reader.keys, reader.fold_classes, reader.fold_members, reader.ignore_case)
      end

      # `fold_classes` and `fold_members` are those of `CaseFolds`.
      #
      #: (Array[Node] nodes, Array[Key] keys, Array[u32] fold_classes, Array[u32] fold_members, bool ignore_case) -> void
      def initialize(nodes, keys, fold_classes, fold_members, ignore_case)
        @nodes = nodes
        @keys = keys
        @fold_classes = fold_classes
        @fold_members = fold_members
        @ignore_case = ignore_case
        @sequences = []
        evaluate
      end

      private

      # Under `i`, a sequence whose case folding is that of a character of the
      # set, as `ss` of `ß`, is in the set too.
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
        found.sort_by! { |k| [-@keys[k].codes.size, k] }
        found.each { @sequences << @keys[it].codes }
      end

      #: () -> void
      def index_nodes
        @parents = Array.new(@nodes.size, 0)
        @num_children = Array.new(@nodes.size, 0)
        @strings_of_keys = Array.new(@keys.size) { [] }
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

      # Gives the nodes marked as having the sequence of the key `k`: the items
      # and their ancestors. `visited` is all false before and after.
      #
      #: (usize k, Array[bool] members, Array[usize] counts, Array[bool] visited) -> Array[usize]
      def mark_members(k, members, counts, visited)
        marked = [] #: Array[usize]
        @strings_of_keys[k].each { mark_up(it, marked, visited) }
        chars = @keys[k].chars
        unless chars.empty?
          @ranges_nodes.each { mark_up(it, marked, visited) if chars_in?(chars, @nodes[it].ranges) }
        end
        # The children, after their parents, are marked first.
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

      #: (Array[u32] chars, Array[C::code_range] ranges) -> bool
      def chars_in?(chars, ranges) = chars.any? { CodeRanges.include?(ranges, it) }

      #: () -> Array[C::code_range]
      def singles_of_nodes
        results = Array.new(@nodes.size, []) #: Array[Array[C::code_range]]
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

      #: (usize i, Array[Array[C::code_range]] results) -> Array[C::code_range]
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

      # All the children at once, as one by one would copy those before each.
      # The ranges of a child may be the encoding's, so they are not added to.
      #
      #: (usize i, Array[Array[C::code_range]] results) -> Array[C::code_range]
      def union_of_children(i, results)
        union = [] #: Array[C::code_range]
        child = i + 1
        while child < @nodes[i].subtree_end
          results[child].each { union << it }
          child = @nodes[child].subtree_end
        end
        CodeRanges.normalize(union)
      end

      #: (Array[usize] keys) -> Array[C::code_range]
      def chars_of_keys(keys)
        ranges = [] #: Array[C::code_range]
        keys.each do |k|
          @keys[k].chars.each { ranges << (it..it) }
        end
        CodeRanges.normalize(ranges)
      end

      #: (Array[C::code_range] ranges) -> Array[C::code_range]
      def close(ranges)
        classes = @fold_classes
        members = @fold_members
        added = [] #: Array[C::code_range]
        m = 0 #: usize
        ranges.each do |range|
          m = CaseFolds.first_member(members, m, range.first)
          while m < members.size && members[m] <= range.last
            offset = members[m + 1] #: usize
            m += 2
            added << (classes[offset + 1]..classes[offset + 1]) if classes[offset] == 1
            count = offset + 1 + classes[offset]
            classes[count].times { |k| added << (classes[count + 1 + k]..classes[count + 1 + k]) }
          end
        end
        CodeRanges.union(ranges, added)
      end

      class Reader
        # @rbs!
        #   # @kikyo fields: expr_end node
        #   type operation = [usize, usize]

        # @rbs @exprs: Array[Runtime::flat_class_expr_t]
        # @rbs @names: Names
        # @rbs @char_sets: CharSets
        # @rbs @folds: CaseFolds
        # @rbs @mode: C::charset_mode_t
        # @rbs @case_fold: C::case_fold_t
        # @rbs @string_escapes: bool
        # @rbs @key_indices: Hash[Array[u32], usize]

        attr_reader :nodes #: Array[Node]

        attr_reader :keys #: Array[Key]

        # None without `i`.
        attr_reader :fold_classes #: Array[u32]

        # None without `i`.
        attr_reader :fold_members #: Array[u32]

        attr_reader :ignore_case #: bool

        #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, usize i, Names names,
        #   CharSets char_sets, CaseFolds folds) -> void
        def initialize(nodes, exprs, i, names, char_sets, folds)
          node = nodes[i]
          @exprs = exprs
          @names = names
          @char_sets = char_sets
          @folds = folds
          @mode = node[:charset_mode]
          @case_fold = node[:case_fold]
          @string_escapes = node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES)
          @ignore_case = node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          @nodes = []
          @keys = []
          @key_indices = {}
          case node[:type]
          when C::NODE_TYPE_CHAR_CLASS, C::NODE_TYPE_CHAR_PROP then expression(node[:expr])
          else raise ArgumentError, "not a set: #{node[:type]}"
          end
          add_multi_folds
          @fold_classes = @ignore_case ? @folds.fold_classes(@case_fold, @mode) : []
          @fold_members = @ignore_case ? @folds.fold_members(@case_fold, @mode) : []
        end

        private

        #: (usize root) -> void
        def expression(root)
          exprs = @exprs
          stop = exprs[root][:subtree_end]
          operations = [] #: Array[operation]
          e = root
          while e < stop
            close_operations(operations, e)
            expr = exprs[e]
            case expr[:type]
            when C::CLASS_EXPR_COMPLEMENT, C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION, C::CLASS_EXPR_DIFFERENCE,
                 C::CLASS_EXPR_SYMMETRIC_DIFFERENCE
              operations << [expr[:subtree_end], operation(expr)]
              e += 1
            when C::CLASS_EXPR_CHAR_TYPE, C::CLASS_EXPR_POSIX_BRACKET, C::CLASS_EXPR_CHAR_PROP
              if expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_POSITIVE)
                item(e)
              else
                complement = add_node(:complement, [], [], expr[:span_offset], expr[:span_length])
                item(e)
                @nodes[complement].subtree_end = @nodes.size
              end
              e = expr[:subtree_end]
            else
              item(e)
              e = expr[:subtree_end]
            end
          end
          close_operations(operations, stop)
        end

        #: (Array[operation] operations, usize e) -> void
        def close_operations(operations, e)
          until operations.empty? || operations.last[0] > e
            @nodes[operations.last[1]].subtree_end = @nodes.size
            operations.pop
          end
        end

        #: (Runtime::flat_class_expr_t expr) -> usize
        def operation(expr)
          case expr[:type]
          when C::CLASS_EXPR_COMPLEMENT then add_node(:complement, [], [], expr[:span_offset], expr[:span_length])
          when C::CLASS_EXPR_UNION then add_node(:union, [], [], 0, 0)
          when C::CLASS_EXPR_INTERSECTION then add_node(:intersection, [], [], 0, 0)
          when C::CLASS_EXPR_DIFFERENCE then add_node(:difference, [], [], 0, 0)
          else add_node(:symmetric_difference, [], [], 0, 0)
          end
        end

        #: (usize e) -> void
        def item(e)
          expr = @exprs[e]
          case expr[:type]
          when C::CLASS_EXPR_CODE then add_node(:ranges, [expr[:code]..expr[:code]], [], 0, 0)
          when C::CLASS_EXPR_RANGE then add_node(:ranges, @char_sets.range(e, @mode, @string_escapes), [], 0, 0)
          when C::CLASS_EXPR_CHAR_TYPE, C::CLASS_EXPR_POSIX_BRACKET
            add_node(:ranges, @char_sets.named(e, true, @mode), [], 0, 0)
          when C::CLASS_EXPR_CHAR_PROP
            prop_kind, number = @names.prop(expr[:name], expr[:name_offset], expr[:name_length], @mode, true, @string_escapes)
            if prop_kind == C::PROP_NAME_CHAR
              add_node(:ranges, @char_sets.prop(number, @mode), [], 0, 0)
            else
              strings(@char_sets.string_prop(number, @mode))
            end
          when C::CLASS_EXPR_CHAR_NAME
            name_kind, codes = @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], @mode, @string_escapes)
            name_kind == C::CHAR_NAME_CHAR ? add_node(:ranges, [codes[0]..codes[0]], [], 0, 0) : strings([codes])
          when C::CLASS_EXPR_STRING then strings([string_codes(e)])
          else raise NotImplementedError, "class item #{expr[:type]}"
          end
        end

        #: (usize e) -> Array[u32]
        def string_codes(e)
          codes = [] #: Array[u32]
          child = e + 1
          while child < @exprs[e][:subtree_end]
            expr = @exprs[child]
            if expr[:type] == C::CLASS_EXPR_CODE
              codes << expr[:code]
            else
              @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], @mode, @string_escapes)[1].each { codes << it }
            end
            child = expr[:subtree_end]
          end
          codes
        end

        #: (Array[Array[u32]] list) -> usize
        def strings(list)
          keys = list.map { key_index(key(it)) }
          add_node(:strings, [], keys.uniq, 0, 0)
        end

        #: (kind kind, Array[C::code_range] ranges, Array[usize] keys, usize span_offset, usize span_length) -> usize
        def add_node(kind, ranges, keys, span_offset, span_length)
          @nodes << Node.new(kind, @nodes.size + 1, ranges, keys, span_offset, span_length)
          @nodes.size - 1
        end

        #: () -> void
        def add_multi_folds
          return unless @ignore_case

          chars = @folds.multi_fold_chars(@case_fold, @mode)
          @folds.multi_folds(@case_fold, @mode).each_with_index do |codes, j|
            k = (@key_indices[codes] ||= @keys.size)
            @keys << Key.new(codes, chars[j]) if k == @keys.size
          end
        end

        #: (Array[u32] codes) -> usize
        def key_index(codes)
          k = (@key_indices[codes] ||= @keys.size)
          @keys << Key.new(codes, chars_of(codes)) if k == @keys.size
          k
        end

        #: (Array[u32] codes) -> Array[u32]
        def key(codes)
          return codes unless @ignore_case

          folded = [] #: Array[u32]
          codes.each { |code| @folds.fold(code, @case_fold, @mode).each { folded << it } }
          folded
        end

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
