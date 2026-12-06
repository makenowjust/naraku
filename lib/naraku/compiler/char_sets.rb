# frozen_string_literal: true

module Naraku
  class Compiler
    # The sets of characters of the nodes that read one character (character
    # types, properties, character classes), as code ranges
    # (`CodeRanges`) in the encoding the pattern is compiled for. It reads
    # the nodes and the expressions of the classes of the tree (`Tree`), and
    # is translated to C (kikyo/README.md).
    class CharSets # :nodoc:
      # @rbs!
      #   # A property of characters and the charset of a mode: the key of
      #   # the table of the ranges of the properties.
      #   %a{fields: prop mode}
      #   type prop_key = [u32, charset_mode]
      #
      #   # The characters that a set reads, and the sequences of characters
      #   # (arrays of codes) that it also reads, the shorter first.
      #   %a{fields: singles sequences}
      #   type char_set = [Array[code_range], Array[Array[u32]]]
      #
      #   # Whether the outermost set of a node is a complement, the index of
      #   # the expression of the set without it, and whether that expression
      #   # is read as positive (the item of a property out of a class, whose
      #   # negation is the complement).
      #   %a{fields: complement expr positive}
      #   type outermost = [bool, usize, bool]

      # @rbs @enc: Encoding
      # @rbs @names: Names
      # @rbs @folds: CaseFolds
      # @rbs @props: Hash[prop_key, Array[code_range]]

      #: (Encoding enc, Names names, CaseFolds folds) -> void
      def initialize(enc, names, folds)
        @enc = enc
        @names = names
        @folds = folds
        @props = {}
      end

      # The codes of the property `prop` in the charset of `mode`.
      #
      #: (u32 prop, charset_mode mode) -> Array[code_range]
      def prop(prop, mode)
        @props[[prop, mode]] ||= CodeRanges.normalize(@enc.prop_ranges(prop, mode:)).freeze
      end

      # The word characters, of ASCII only with `ascii_only` (`\b`, `\B`).
      #
      #: (charset_mode mode, bool ascii_only) -> Array[code_range]
      def word(mode, ascii_only) = of_prop(Encoding::CHAR_PROP_WORD, ascii_only, true, mode)

      # A character type or a POSIX bracket (the expression `e` of `tree`): the
      # codes of its property, of ASCII only if it is so, or the others unless
      # `positive`.
      #
      #: (Tree tree, usize e, bool positive, charset_mode mode) -> Array[code_range]
      def named(tree, e, positive, mode)
        expr = tree.exprs[e]
        number = expr.type == :char_type ? char_type_prop(expr.char_type) : posix_class_prop(expr.posix_class)
        of_prop(number, expr.is_ascii_only, positive, mode)
      end

      # The codes of a range of a class (the expression `e` of `tree`, whose
      # children are its ends; `string_escapes` of the class).
      #
      #: (Tree tree, usize e, charset_mode mode, bool string_escapes) -> Array[code_range]
      def range(tree, e, mode, string_escapes)
        first = range_end(tree, e + 1, mode, string_escapes)
        last = range_end(tree, tree.exprs[e + 1].subtree_end, mode, string_escapes)
        expr = tree.exprs[e]
        raise PatternError.new(ErrorCode::CHAR_CLASS_RANGE_OUT_OF_ORDER, expr.span_offset, expr.span_length) if first > last

        [[first, last]]
      end

      # The set of a node that reads one character (the node `i` of `tree`),
      # without `i` (or a character type, which does not fold) and
      # `(*class_sets)`: the characters it reads (a class also reads its
      # strings, `strings`).
      #
      #: (Tree tree, usize i) -> Array[code_range]
      def of_node(tree, i)
        node = tree.nodes[i]
        case node.type
        when :char_type, :char_prop, :char_class
          of_expr(tree, node.expr, node.charset_mode, node.string_escapes, true, false)
        else raise ArgumentError, "not a set: #{node.type}"
        end
      end

      # The strings of a character class without `(*class_sets)` (the node `i`
      # of `tree`), as arrays of codes, the shorter first: those written in it
      # (under `(*string_escapes)`) that the set operations leave, none in a
      # complement. The set operations take a string as an element, as a
      # character (`[\q{ab|c}&&\q{ab}]` has `ab`).
      #
      #: (Tree tree, usize i) -> Array[Array[u32]]
      def strings(tree, i) = by_length(written_strings(tree, i))

      # Looks up the names of the properties and of the characters of a class
      # (the node `i` of `tree`; `class_sets` of the class), and checks its
      # ranges, in the order of the pattern (the ends of a range with the
      # range), so that an error is given at the first.
      #
      #: (Tree tree, usize i, bool class_sets) -> void
      def check_names(tree, i, class_sets)
        node = tree.nodes[i]
        mode = node.charset_mode
        string_escapes = node.string_escapes
        e = node.expr
        while e < tree.exprs[node.expr].subtree_end
          expr = tree.exprs[e]
          case expr.type
          when :char_prop then @names.prop(expr.name, expr.name_offset, expr.name_length, mode, class_sets, string_escapes)
          when :char_name then @names.char_name(expr.name, expr.name_offset, expr.name_length, mode, string_escapes)
          when :range then range(tree, e, mode, string_escapes)
          end
          e = expr.type == :range ? expr.subtree_end : e + 1
        end
      end

      # Checks the complements of a class without `(*class_sets)` (the node
      # `i` of `tree`): a complement of a set that has a string is an error of
      # the pattern, at the span of the complement (the first, from the
      # outermost). It is decided on the characters and the strings as
      # written, after the set operations, before the case folding widens the
      # set (`[^ß]` under `i` has no string).
      #
      #: (Tree tree, usize i) -> void
      def check_complements(tree, i)
        node = tree.nodes[i]
        return unless node.type == :char_class && node.string_escapes

        check_complements_in(tree, node.expr, node.charset_mode)
      end

      # The set of a node that reads one character under `i` (a property or a
      # character class, without `(*class_sets)`; the node `i` of `tree`): the
      # characters it reads, and the case foldings of the sequences it also
      # reads (of two characters or more, or the empty string), the shortest
      # first.
      #
      # - The set operations work on the characters as written, and the case
      #   folding widens the result once, at the outermost class. A complement
      #   nested in the class, and `\P{...}` in the class, are the complements
      #   of the characters as written.
      # - The outermost complement (`[^...]`, and `\P{...}` out of a class) is
      #   taken after the widening. It does not read the sequences.
      # - The items defined as ASCII (`\w` and the POSIX brackets limited to
      #   ASCII, `[:ascii:]`, `\p{ASCII}`) do not widen across ASCII and the
      #   other characters.
      # - A character of the set whose case folding is two characters or more
      #   (`ß` to `ss`) makes the set read the sequences of the same case
      #   folding (`ss`, `SS`, ...), out of a complement. A character whose
      #   case folding is that of a sequence is read as one character.
      # - A string of the set (under `(*string_escapes)`) makes it read the
      #   characters and the sequences of the same case folding (`\q{ss}`
      #   reads `ß`, `ẞ` and `SS`).
      #
      #: (Tree tree, usize i) -> char_set
      def ignore_case(tree, i)
        node = tree.nodes[i]
        mode = node.charset_mode
        case_fold = node.case_fold
        complement, e, positive = outermost(tree, i)
        written = of_expr(tree, e, mode, node.string_escapes, true, positive)
        widened = widen(written, of_expr(tree, e, mode, node.string_escapes, false, positive), case_fold, mode)
        return [CodeRanges.complement(widened), []] if complement

        folded_strings = [] #: Array[Array[u32]]
        written_strings(tree, i).each do |codes|
          folded = [] #: Array[u32]
          codes.each { |code| @folds.fold(code, case_fold, mode).each { folded << it } }
          folded_strings << folded
        end
        sequences = by_length(folded_strings + sequences(written, case_fold, mode))
        singles = [] #: Array[code_range]
        sequences.each do |codes|
          next if codes.empty?

          @folds.folding_to(codes, case_fold, mode).each { singles << [it, it] }
        end
        [CodeRanges.union(widened, singles), sequences]
      end

      private

      # The codes of the property `prop`, of ASCII only with `ascii_only`, or
      # the others unless `positive`.
      #
      #: (u32 prop, bool ascii_only, bool positive, charset_mode mode) -> Array[code_range]
      def of_prop(prop, ascii_only, positive, mode)
        ranges = prop(prop, mode)
        ranges = CodeRanges.intersection(ranges, prop(Encoding::CHAR_PROP_ASCII, mode)) if ascii_only
        positive ? ranges : CodeRanges.complement(ranges)
      end

      # The property of a character type.
      #
      #: (char_type char_type) -> u32
      def char_type_prop(char_type)
        case char_type
        when :word then Encoding::CHAR_PROP_WORD
        when :digit then Encoding::CHAR_PROP_DIGIT
        when :space then Encoding::CHAR_PROP_SPACE
        when :hex_digit then Encoding::CHAR_PROP_XDIGIT
        end
      end

      # The property of a POSIX bracket.
      #
      #: (posix_class posix_class) -> u32
      def posix_class_prop(posix_class)
        case posix_class
        when :alnum then Encoding::CHAR_PROP_ALNUM
        when :alpha then Encoding::CHAR_PROP_ALPHA
        when :blank then Encoding::CHAR_PROP_BLANK
        when :cntrl then Encoding::CHAR_PROP_CNTRL
        when :digit then Encoding::CHAR_PROP_DIGIT
        when :graph then Encoding::CHAR_PROP_GRAPH
        when :lower then Encoding::CHAR_PROP_LOWER
        when :print then Encoding::CHAR_PROP_PRINT
        when :punct then Encoding::CHAR_PROP_XPOSIXPUNCT
        when :space then Encoding::CHAR_PROP_SPACE
        when :upper then Encoding::CHAR_PROP_UPPER
        when :xdigit then Encoding::CHAR_PROP_XDIGIT
        when :ascii then Encoding::CHAR_PROP_ASCII
        when :word then Encoding::CHAR_PROP_WORD
        end
      end

      # The character of an end of a range (the expression `e` of `tree`): a
      # code, or a name of `\N{...}`.
      #
      #: (Tree tree, usize e, charset_mode mode, bool string_escapes) -> u32
      def range_end(tree, e, mode, string_escapes)
        expr = tree.exprs[e]
        return expr.code unless expr.type == :char_name

        @names.range_end(expr.name, expr.name_offset, expr.name_length, mode, string_escapes)
      end

      # Whether the outermost set of the node `i` of `tree` is a complement,
      # and the expression of the set without it.
      #
      #: (Tree tree, usize i) -> outermost
      def outermost(tree, i)
        node = tree.nodes[i]
        expr = tree.exprs[node.expr]
        case node.type
        when :char_prop then [!expr.is_positive, node.expr, true]
        when :char_class then expr.type == :complement ? [true, node.expr + 1, false] : [false, node.expr, false]
        else raise ArgumentError, "not a set that folds: #{node.type}"
        end
      end

      # The characters of `written`, and those whose simple case folding is
      # that of one of them: across ASCII and the other characters, only by
      # one of `not_ascii_items` (the set without the items defined as ASCII).
      #
      #: (Array[code_range] written, Array[code_range] not_ascii_items, CaseFold case_fold, charset_mode mode) -> Array[code_range]
      def widen(written, not_ascii_items, case_fold, mode)
        ascii = prop(Encoding::CHAR_PROP_ASCII, mode)
        added = [] #: Array[code_range]
        @folds.simple_classes(case_fold, mode).each do |codes|
          members = [] #: Array[u32]
          codes.each { members << it if CodeRanges.include?(written, it) }
          next if members.empty? || members.size == codes.size

          # The codes of the class out of the set.
          codes.each do |code|
            next if CodeRanges.include?(written, code)

            ascii_code = CodeRanges.include?(ascii, code)
            widens = members.any? do |other|
              CodeRanges.include?(not_ascii_items, other) || (ascii_code && CodeRanges.include?(ascii, other))
            end
            added << [code, code] if widens
          end
        end
        CodeRanges.union(written, added)
      end

      # The case foldings of two codes or more of the characters of `written`.
      #
      #: (Array[code_range] written, CaseFold case_fold, charset_mode mode) -> Array[Array[u32]]
      def sequences(written, case_fold, mode)
        result = [] #: Array[Array[u32]]
        return result if case_fold.kind == :simple

        @folds.multi_folds(case_fold, mode).each do |code, codes|
          result << codes if CodeRanges.include?(written, code)
        end
        result
      end

      # The sequences (arrays of codes) without the repeated ones, the shorter
      # first, and in their order for the same length.
      #
      #: (Array[Array[u32]] sequences) -> Array[Array[u32]]
      def by_length(sequences)
        unique = sequences.uniq
        order = [] #: Array[usize]
        unique.size.times { order << it }
        order.sort_by! { |k| [unique[k].size, k] }
        result = [] #: Array[Array[u32]]
        order.each { result << unique[it] } # rubocop:disable Style/MapIntoArray
        result
      end

      # The strings of a class without `(*class_sets)` (the node `i` of `tree`)
      # that the set operations leave, as arrays of codes, in the order they
      # are written.
      #
      #: (Tree tree, usize i) -> Array[Array[u32]]
      def written_strings(tree, i)
        node = tree.nodes[i]
        return [] unless node.type == :char_class && node.string_escapes

        complement, e, = outermost(tree, i)
        complement ? [] : strings_of(tree, e, node.charset_mode)
      end

      # The strings of the expression `e` of `tree` (of a class under
      # `(*string_escapes)`), after the set operations: a string item, or a
      # named character sequence. A complement has characters only. The items
      # are read in their order (their names looked up), and then the
      # operations from the last, after their children.
      #
      #: (Tree tree, usize e, charset_mode mode) -> Array[Array[u32]]
      def strings_of(tree, e, mode)
        exprs = tree.exprs
        stop = exprs[e].subtree_end
        results = Array.new(stop - e, []) #: Array[Array[Array[u32]]]
        operations = [] #: Array[usize]
        i = e
        while i < stop
          expr = exprs[i]
          case expr.type
          when :union, :intersection
            operations << i
            i += 1
          else
            results[i - e] = string_codes(tree, i, mode)
            i = expr.subtree_end
          end
        end
        k = operations.size
        while k.positive?
          k -= 1
          i = operations[k]
          results[i - e] =
            if exprs[i].type == :union then union_of_strings(tree, i, e, results)
            else intersection_of_strings(tree, i, e, results)
            end
        end
        results[0]
      end

      # The strings of the children of the union `i` (the expressions from `e`
      # have theirs in `results`), without the repeated ones.
      #
      #: (Tree tree, usize i, usize e, Array[Array[Array[u32]]] results) -> Array[Array[u32]]
      def union_of_strings(tree, i, e, results)
        list = [] #: Array[Array[u32]]
        child = i + 1
        while child < tree.exprs[i].subtree_end
          results[child - e].each { list << it }
          child = tree.exprs[child].subtree_end
        end
        list.uniq
      end

      # The strings of the first child of the intersection `i` that the others
      # have (the expressions from `e` have theirs in `results`).
      #
      #: (Tree tree, usize i, usize e, Array[Array[Array[u32]]] results) -> Array[Array[u32]]
      def intersection_of_strings(tree, i, e, results)
        list = [] #: Array[Array[u32]]
        results[i + 1 - e].each do |codes|
          all = true
          child = tree.exprs[i + 1].subtree_end
          while child < tree.exprs[i].subtree_end
            all = false unless results[child - e].include?(codes)
            child = tree.exprs[child].subtree_end
          end
          list << codes if all
        end
        list
      end

      # The codes of a string item, or of `\N{...}` that names a named
      # character sequence (none for a character, or another item), as the
      # strings of the item (the expression `e` of `tree`).
      #
      #: (Tree tree, usize e, charset_mode mode) -> Array[Array[u32]]
      def string_codes(tree, e, mode)
        expr = tree.exprs[e]
        case expr.type
        when :char_name
          kind, codes = @names.char_name(expr.name, expr.name_offset, expr.name_length, mode, true)
          kind == :sequence ? [codes] : []
        when :string
          string = [] #: Array[u32]
          child = e + 1
          while child < expr.subtree_end
            item = tree.exprs[child]
            if item.type == :code
              string << item.code
            else
              @names.char_name(item.name, item.name_offset, item.name_length, mode, true)[1].each { string << it }
            end
            child = item.subtree_end
          end
          [string]
        else []
        end
      end

      #: (Tree tree, usize e, charset_mode mode) -> void
      def check_complements_in(tree, e, mode)
        i = e
        while i < tree.exprs[e].subtree_end
          expr = tree.exprs[i]
          case expr.type
          when :complement
            raise PatternError.new(ErrorCode::COMPLEMENT_OF_STRINGS, expr.span_offset, expr.span_length) unless strings_of(tree, i + 1, mode).empty?

            i += 1
          when :union, :intersection then i += 1
          else i = expr.subtree_end
          end
        end
      end

      # The characters of the expression `e` of `tree` (`string_escapes` of
      # the class; the item at `e` read as positive if `positive`). Without
      # `ascii_items`, the items defined as ASCII are empty. The items are read
      # in their order (their names looked up), and then the operations from
      # the last, after their children.
      #
      #: (Tree tree, usize e, charset_mode mode, bool string_escapes, bool ascii_items, bool positive) -> Array[code_range]
      def of_expr(tree, e, mode, string_escapes, ascii_items, positive)
        exprs = tree.exprs
        stop = exprs[e].subtree_end
        results = Array.new(stop - e, []) #: Array[Array[code_range]]
        operations = [] #: Array[usize]
        i = e
        while i < stop
          expr = exprs[i]
          case expr.type
          when :union, :intersection, :complement
            operations << i
            i += 1
          else
            results[i - e] = of_item(tree, i, mode, string_escapes, ascii_items, positive && i == e)
            i = expr.subtree_end
          end
        end
        k = operations.size
        while k.positive?
          k -= 1
          i = operations[k]
          results[i - e] =
            if exprs[i].type == :complement then CodeRanges.complement(results[i + 1 - e])
            else combine(tree, i, e, results)
            end
        end
        results[0]
      end

      # The characters of the union or the intersection `i` of the characters
      # of its children (the expressions from `e` have theirs in `results`).
      # The union is of the ranges of all the children at once: one by one,
      # each would copy those before it.
      #
      #: (Tree tree, usize i, usize e, Array[Array[code_range]] results) -> Array[code_range]
      def combine(tree, i, e, results)
        union = tree.exprs[i].type == :union
        result = union ? [] : [[0, CodeRanges::MAX_CODE]] #: Array[code_range]
        child = i + 1
        while child < tree.exprs[i].subtree_end
          other = results[child - e]
          if union
            other.each { result << it }
          else
            result = CodeRanges.intersection(result, other)
          end
          child = tree.exprs[child].subtree_end
        end
        union ? CodeRanges.normalize(result) : result
      end

      # The characters of an item of a class (the expression `e` of `tree`;
      # read as positive if `positive`).
      #
      #: (Tree tree, usize e, charset_mode mode, bool string_escapes, bool ascii_items, bool positive) -> Array[code_range]
      def of_item(tree, e, mode, string_escapes, ascii_items, positive)
        expr = tree.exprs[e]
        case expr.type
        when :code then [[expr.code, expr.code]]
        when :range then range(tree, e, mode, string_escapes)
        when :char_type
          return [] if !ascii_items && expr.is_ascii_only

          named(tree, e, positive || expr.is_positive, mode)
        when :posix_class
          return [] if !ascii_items && (expr.is_ascii_only || expr.posix_class == :ascii)

          named(tree, e, positive || expr.is_positive, mode)
        when :char_prop
          _, number = @names.prop(expr.name, expr.name_offset, expr.name_length, mode, false, string_escapes)
          return [] if !ascii_items && number == Encoding::CHAR_PROP_ASCII

          ranges = prop(number, mode)
          positive || expr.is_positive ? ranges : CodeRanges.complement(ranges)
        when :char_name
          # A named character sequence is a string.
          kind, codes = @names.char_name(expr.name, expr.name_offset, expr.name_length, mode, string_escapes)
          kind == :char ? [[codes[0], codes[0]]] : []
        when :string then []
        else raise NotImplementedError, "class item #{expr.type}"
        end
      end
    end
  end
end
