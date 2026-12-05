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
    # The set is made from the parts of its expression (`Reader` reads them
    # from the tree of the parser); the set operations on them are translated
    # to C (tools/lib/kikyo/README.md).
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
        :ranges, #: Array[code_range]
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

      # The characters the set reads, as code ranges.
      attr_reader :singles #: Array[code_range]

      # The keys of two codes or more of the sequences the set reads, the
      # longer first, then the key of the empty string (no codes) if the set
      # has it.
      attr_reader :sequences #: Array[Array[u32]]

      # The set of a node (a character class, or a property out of a class).
      #
      # @rbs skip
      def self.of_node(node, enc, names, char_sets, folds, errors)
        reader = Reader.new(node, enc, names, char_sets, folds)
        new(reader.nodes, reader.keys, reader.fold_classes, reader.ignore_case)
      rescue PatternError => e
        errors.raise_at(e.code, e.offset, e.length)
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
        members = Array.new(@nodes.size, false)
        found = [] #: Array[usize]
        error_at = @nodes.size
        @keys.each_with_index do |key, k|
          next if key.codes.size == 1

          mark_members(k, members)
          found << k if members[0]
          i = 0 #: usize
          while i < error_at
            error_at = i if @nodes[i].kind == :complement && members[i + 1]
            i += 1
          end
        end
        if error_at < @nodes.size
          node = @nodes[error_at]
          raise PatternError.new(ErrorCode::COMPLEMENT_OF_STRINGS, node.span_offset, node.span_length)
        end

        @singles = singles_of_nodes
        # The longer first, and in their order for the same length (the empty
        # string last).
        found.sort_by! { |k| [-@keys[k].codes.size, k] }
        found.each { @sequences << @keys[it].codes }
      end

      # Marks the nodes that have the sequence of the key `k`. A complement
      # does not read a sequence.
      #
      #: (usize k, Array[bool] members) -> void
      def mark_members(k, members)
        i = @nodes.size
        while i.positive?
          i -= 1
          node = @nodes[i]
          count = count_members(i, members)
          members[i] =
            case node.kind
            when :ranges then chars_in?(@keys[k].chars, node.ranges)
            when :strings then node.keys.include?(k)
            when :union then count.positive?
            when :intersection then count == count_children(i)
            when :difference then members[i + 1] && count == 1
            when :symmetric_difference then count.odd?
            when :complement then false
            end
        end
      end

      # Whether one of the characters `chars` is in `ranges`.
      #
      #: (Array[u32] chars, Array[code_range] ranges) -> bool
      def chars_in?(chars, ranges) = chars.any? { CodeRanges.include?(ranges, it) }

      # The number of the children of the node `i` that are members.
      #
      #: (usize i, Array[bool] members) -> usize
      def count_members(i, members)
        count = 0 #: usize
        child = i + 1
        while child < @nodes[i].subtree_end
          count += 1 if members[child]
          child = @nodes[child].subtree_end
        end
        count
      end

      #: (usize i) -> usize
      def count_children(i)
        count = 0 #: usize
        child = i + 1
        while child < @nodes[i].subtree_end
          count += 1
          child = @nodes[child].subtree_end
        end
        count
      end

      # The characters of the expression: the characters whose key is in it.
      # Under `i`, each item has the characters whose keys are those of its
      # members (it is closed), and so has each set made from them. The nodes
      # are made from the last, after their children.
      #
      #: () -> Array[code_range]
      def singles_of_nodes
        results = Array.new(@nodes.size, []) #: Array[Array[code_range]]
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
      #: (usize i, Array[Array[code_range]] results) -> Array[code_range]
      def combine(i, results)
        kind = @nodes[i].kind
        result = results[i + 1]
        child = @nodes[i + 1].subtree_end
        while child < @nodes[i].subtree_end
          other = results[child]
          result =
            case kind
            when :union then CodeRanges.union(result, other)
            when :intersection then CodeRanges.intersection(result, other)
            when :difference then CodeRanges.difference(result, other)
            else CodeRanges.union(CodeRanges.difference(result, other), CodeRanges.difference(other, result))
            end
          child = @nodes[child].subtree_end
        end
        result
      end

      # The characters whose keys are `keys`.
      #
      #: (Array[usize] keys) -> Array[code_range]
      def chars_of_keys(keys)
        ranges = [] #: Array[code_range]
        keys.each do |k|
          @keys[k].chars.each { ranges << [it, it] }
        end
        CodeRanges.normalize(ranges)
      end

      # The characters whose key is that of a character of `ranges`.
      #
      #: (Array[code_range] ranges) -> Array[code_range]
      def close(ranges)
        added = [] #: Array[code_range]
        @fold_classes.each do |codes|
          next unless chars_in?(codes, ranges)

          codes.each { added << [it, it] }
        end
        CodeRanges.union(ranges, added)
      end

      # The parts of a set as the parser writes it: the expression (in
      # pre-order), the keys and the case folding. It reads the tree of the
      # parser, and takes the names and the case foldings from the encoding,
      # in Ruby only for now.
      #
      # @rbs skip
      class Reader
        NEGATABLE_ITEMS = %i[char_type posix_class char_prop].freeze

        attr_reader :nodes, :keys, :fold_classes, :ignore_case

        def initialize(node, enc, names, char_sets, folds)
          @enc = enc
          @names = names
          @char_sets = char_sets
          @folds = folds
          @mode = node[:charset_mode]
          @case_fold = node[:case_fold]
          @string_escapes = node[:string_escapes]
          @ignore_case = node[:is_ignore_case]
          @nodes = []
          @keys = []
          @key_indices = {}
          expression(node)
          add_multi_folds
          @fold_classes = @ignore_case ? @folds.classes(@case_fold, @mode) : []
        end

        private

        def expression(node)
          case node[:type]
          when :char_class then item(node[:expr])
          when :char_prop then item(node)
          else raise ArgumentError, "not a set: #{node[:type]}"
          end
        end

        # Adds the nodes of an item, with the items made sets: `:ranges` (the
        # codes as written) or `:strings` (the keys of arrays of codes), and
        # the negated items made complements of the positive ones.
        def item(expr)
          negated = NEGATABLE_ITEMS.include?(expr[:type]) && expr[:is_positive] == false
          return complement_of(expr) { item(expr.merge(is_positive: true)) } if negated

          case expr[:type]
          when :code then ranges([[expr[:code], expr[:code]]])
          when :range then ranges(@char_sets.range(expr, @mode, @string_escapes))
          when :char_type then ranges(@char_sets.named(expr[:char_type], expr[:is_ascii_only], true, @mode))
          when :posix_class then ranges(@char_sets.named(expr[:posix_class], expr[:is_ascii_only], true, @mode))
          when :char_prop
            kind, number = @names.prop(expr[:name], expr[:name_offset], expr[:name_length], @mode, true, @string_escapes)
            kind == :char ? ranges(@char_sets.prop(number, @mode)) : strings(@enc.string_prop_strings(number, mode: @mode))
          when :char_name
            kind, codes = @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], @mode, @string_escapes)
            kind == :char ? ranges([[codes[0], codes[0]]]) : strings([codes])
          when :string then strings([string_codes(expr)])
          when :complement then complement_of(expr) { item(expr[:child]) }
          when :union, :intersection, :difference, :symmetric_difference
            operation(expr[:type], 0, 0) { expr[:children].each { item(it) } }
          else raise NotImplementedError, "class item #{expr[:type]}"
          end
        end

        # The codes of a string item, a name in it giving all the characters it
        # names.
        def string_codes(expr)
          expr[:children].flat_map do |child|
            next [child[:code]] if child[:type] == :code

            @names.char_name(child[:name], child[:name_offset], child[:name_length], @mode, @string_escapes)[1]
          end
        end

        def ranges(codes) = add_node(:ranges, codes, [], 0, 0)
        def strings(list) = add_node(:strings, [], list.map { key_index(key(it)) }.uniq, 0, 0)

        def complement_of(written, &)
          operation(:complement, written[:span_offset], written[:span_length], &)
        end

        # Adds a node of an operation, whose children the block adds.
        def operation(kind, span_offset, span_length)
          i = add_node(kind, [], [], span_offset, span_length)
          yield
          @nodes[i].subtree_end = @nodes.size
        end

        def add_node(kind, ranges, keys, span_offset, span_length)
          @nodes << Node.new(kind, @nodes.size + 1, ranges, keys, span_offset, span_length)
          @nodes.size - 1
        end

        # Under the full case folding, the keys of the characters whose case
        # folding is two codes or more.
        def add_multi_folds
          return unless @ignore_case && !@case_fold.simple?

          @folds.multi_folds(@case_fold, @mode).each_value { key_index(it) }
        end

        # The index of the key `codes`, added with its characters.
        def key_index(codes)
          @key_indices[codes] ||= begin
            @keys << Key.new(codes, chars_of(codes))
            @keys.size - 1
          end
        end

        # The key of a character or a sequence of characters (`codes`).
        def key(codes)
          @ignore_case ? codes.flat_map { @folds.fold(it, @case_fold, @mode) } : codes
        end

        # The characters whose key is `k` (none for the empty string).
        def chars_of(k)
          return [] if k.empty?
          return k.size == 1 ? [k[0]] : [] unless @ignore_case

          @folds.folding_to(k, @case_fold, @mode)
        end
      end
    end
  end
end
