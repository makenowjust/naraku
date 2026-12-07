# frozen_string_literal: true

module Naraku
  class Compiler
    # The sets of characters of the nodes that read one character, as code
    # ranges in the encoding the pattern is compiled for.
    class CharSets # :nodoc:
      # @rbs!
      #   %a{fields: prop mode}
      #   type prop_key = [u32, C::charset_mode_t]
      #
      #   # The sequences are the shorter first.
      #   %a{fields: singles sequences}
      #   type char_set = [Array[C::range], Array[Array[u32]]]
      #
      #   # `expr` is the set without the outermost complement, read as
      #   # positive if `positive` (a property out of a class).
      #   %a{fields: complement expr positive}
      #   type outermost = [bool, usize, bool]

      # @rbs @enc: C::Encoding
      # @rbs @encoding_cache: C::EncodingCache
      # @rbs @names: Names
      # @rbs @folds: CaseFolds
      # @rbs @props: Hash[prop_key, Array[C::range]]

      #: (C::Encoding enc, C::EncodingCache encoding_cache, Names names, CaseFolds folds) -> void
      def initialize(enc, encoding_cache, names, folds)
        @enc = enc
        @encoding_cache = encoding_cache
        @names = names
        @folds = folds
        @props = {}
      end

      #: (C::char_prop_t prop, C::charset_mode_t mode) -> Array[C::range]
      def prop(prop, mode)
        @props[[prop, mode]] ||= prop_ranges(prop, mode)
      end

      #: (C::string_prop_t prop, C::charset_mode_t mode) -> Array[Array[u32]]
      def string_prop(prop, mode) = C.encoding_string_prop_strings_cached(@enc, mode, prop, @encoding_cache)

      #: (C::charset_mode_t mode, bool ascii_only) -> Array[C::range]
      def word(mode, ascii_only) = of_prop(C::CHAR_PROP_WORD, ascii_only, true, mode)

      # The codes of a character type or a POSIX bracket, or the others unless
      # `positive`.
      #
      #: (Tree tree, usize e, bool positive, C::charset_mode_t mode) -> Array[C::range]
      def named(tree, e, positive, mode)
        expr = tree.exprs[e]
        number = expr.type == C::CLASS_EXPR_CHAR_TYPE ? char_type_prop(expr.char_type) : posix_class_prop(expr.posix_class)
        of_prop(number, expr.is_ascii_only, positive, mode)
      end

      #: (Tree tree, usize e, C::charset_mode_t mode, bool string_escapes) -> Array[C::range]
      def range(tree, e, mode, string_escapes)
        first = range_end(tree, e + 1, mode, string_escapes)
        last = range_end(tree, tree.exprs[e + 1].subtree_end, mode, string_escapes)
        expr = tree.exprs[e]
        raise PatternError.new(C::ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER, expr.span_offset, expr.span_length) if first > last

        [first..last]
      end

      # The characters that a node reads, without `i` and `(*class_sets)`. A
      # class also reads its `strings`.
      #
      #: (Tree tree, usize i) -> Array[C::range]
      def of_node(tree, i)
        node = tree.nodes[i]
        case node.type
        when C::NODE_TYPE_CHAR_TYPE, C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
          of_expr(tree, node.expr, node.charset_mode, node.string_escapes, true, false)
        else raise ArgumentError, "not a set: #{node.type}"
        end
      end

      # The strings of a character class without `(*class_sets)`, the shorter
      # first, that the set operations leave. The set operations take a string
      # as an element, as a character (`[\q{ab|c}&&\q{ab}]` has `ab`).
      #
      #: (Tree tree, usize i) -> Array[Array[u32]]
      def strings(tree, i) = by_length(written_strings(tree, i))

      # Looks up the names of a class and checks its ranges in the order of the
      # pattern, so that an error is given at the first.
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
          when C::CLASS_EXPR_CHAR_PROP then @names.prop(expr.name, expr.name_offset, expr.name_length, mode, class_sets, string_escapes)
          when C::CLASS_EXPR_CHAR_NAME then @names.char_name(expr.name, expr.name_offset, expr.name_length, mode, string_escapes)
          when C::CLASS_EXPR_RANGE then range(tree, e, mode, string_escapes)
          end
          e = expr.type == C::CLASS_EXPR_RANGE ? expr.subtree_end : e + 1
        end
      end

      # Checks the complements of a class without `(*class_sets)`: a complement
      # of a set that has a string is an error. It is decided before the case
      # folding widens the set (`[^ß]` under `i` has no string).
      #
      #: (Tree tree, usize i) -> void
      def check_complements(tree, i)
        node = tree.nodes[i]
        return unless node.type == C::NODE_TYPE_CHAR_CLASS && node.string_escapes

        check_complements_in(tree, node.expr, node.charset_mode)
      end

      # The set of a node that reads one character under `i`, without
      # `(*class_sets)`.
      #
      # - The set operations work on the characters as written, and the case
      #   folding widens the result once, at the outermost class.
      # - The outermost complement is taken after the widening. It does not
      #   read the sequences.
      # - The items defined as ASCII do not widen across ASCII and the other
      #   characters.
      # - A character whose case folding is two characters or more (`ß` to
      #   `ss`) makes the set read the sequences of the same case folding.
      # - A string of the set makes it read the characters and the sequences
      #   of the same case folding (`\q{ss}` reads `ß`, `ẞ` and `SS`).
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
        singles = [] #: Array[C::range]
        sequences.each do |codes|
          next if codes.empty?

          @folds.folding_to(codes, case_fold, mode).each { singles << (it..it) }
        end
        [CodeRanges.union(widened, singles), sequences]
      end

      private

      #: (C::char_prop_t prop, bool ascii_only, bool positive, C::charset_mode_t mode) -> Array[C::range]
      def of_prop(prop, ascii_only, positive, mode)
        ranges = prop(prop, mode)
        ranges = CodeRanges.intersection(ranges, prop(C::CHAR_PROP_ASCII, mode)) if ascii_only
        positive ? ranges : CodeRanges.complement(ranges)
      end

      #: (C::char_prop_t prop, C::charset_mode_t mode) -> Array[C::range]
      def prop_ranges(prop, mode) = C.encoding_prop_ranges_cached(@enc, mode, prop, @encoding_cache)

      #: (C::char_type_t char_type) -> C::char_prop_t
      def char_type_prop(char_type)
        case char_type
        when C::CHAR_TYPE_WORD then C::CHAR_PROP_WORD
        when C::CHAR_TYPE_DIGIT then C::CHAR_PROP_DIGIT
        when C::CHAR_TYPE_SPACE then C::CHAR_PROP_SPACE
        when C::CHAR_TYPE_HEX_DIGIT then C::CHAR_PROP_XDIGIT
        end
      end

      #: (C::posix_char_class_t posix_class) -> C::char_prop_t
      def posix_class_prop(posix_class)
        case posix_class
        when C::POSIX_CHAR_CLASS_ALNUM then C::CHAR_PROP_ALNUM
        when C::POSIX_CHAR_CLASS_ALPHA then C::CHAR_PROP_ALPHA
        when C::POSIX_CHAR_CLASS_BLANK then C::CHAR_PROP_BLANK
        when C::POSIX_CHAR_CLASS_CNTRL then C::CHAR_PROP_CNTRL
        when C::POSIX_CHAR_CLASS_DIGIT then C::CHAR_PROP_DIGIT
        when C::POSIX_CHAR_CLASS_GRAPH then C::CHAR_PROP_GRAPH
        when C::POSIX_CHAR_CLASS_LOWER then C::CHAR_PROP_LOWER
        when C::POSIX_CHAR_CLASS_PRINT then C::CHAR_PROP_PRINT
        when C::POSIX_CHAR_CLASS_PUNCT then C::CHAR_PROP_XPOSIXPUNCT
        when C::POSIX_CHAR_CLASS_SPACE then C::CHAR_PROP_SPACE
        when C::POSIX_CHAR_CLASS_UPPER then C::CHAR_PROP_UPPER
        when C::POSIX_CHAR_CLASS_XDIGIT then C::CHAR_PROP_XDIGIT
        when C::POSIX_CHAR_CLASS_ASCII then C::CHAR_PROP_ASCII
        when C::POSIX_CHAR_CLASS_WORD then C::CHAR_PROP_WORD
        end
      end

      #: (Tree tree, usize e, C::charset_mode_t mode, bool string_escapes) -> u32
      def range_end(tree, e, mode, string_escapes)
        expr = tree.exprs[e]
        return expr.code unless expr.type == C::CLASS_EXPR_CHAR_NAME

        @names.range_end(expr.name, expr.name_offset, expr.name_length, mode, string_escapes)
      end

      #: (Tree tree, usize i) -> outermost
      def outermost(tree, i)
        node = tree.nodes[i]
        expr = tree.exprs[node.expr]
        case node.type
        when C::NODE_TYPE_CHAR_PROP then [!expr.is_positive, node.expr, true]
        when C::NODE_TYPE_CHAR_CLASS then expr.type == C::CLASS_EXPR_COMPLEMENT ? [true, node.expr + 1, false] : [false, node.expr, false]
        else raise ArgumentError, "not a set that folds: #{node.type}"
        end
      end

      # The characters of `written`, and those whose simple case folding is
      # that of one of them: across ASCII and the other characters, only by
      # one of `not_ascii_items`.
      #
      #: (Array[C::range] written, Array[C::range] not_ascii_items, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[C::range]
      def widen(written, not_ascii_items, case_fold, mode)
        ascii = prop(C::CHAR_PROP_ASCII, mode)
        added = [] #: Array[C::range]
        classes = @folds.simple_classes(case_fold, mode)
        i = 0 #: usize
        while i < classes.size
          folded = i + 1
          codes = folded + 1
          size = 1 + classes[codes] #: usize
          i = codes + size
          members = 0 #: usize
          by_items = false
          ascii_member = false
          k = 0 #: usize
          while k < size
            code = classes[k.zero? ? folded : codes + k]
            k += 1
            next unless CodeRanges.include?(written, code)

            members += 1
            by_items = true if CodeRanges.include?(not_ascii_items, code)
            ascii_member = true if CodeRanges.include?(ascii, code)
          end
          next if members.zero? || members == size

          k = 0
          while k < size
            code = classes[k.zero? ? folded : codes + k]
            k += 1
            next if CodeRanges.include?(written, code)

            added << (code..code) if by_items || (ascii_member && CodeRanges.include?(ascii, code))
          end
        end
        CodeRanges.union(written, added)
      end

      #: (Array[C::range] written, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def sequences(written, case_fold, mode)
        result = [] #: Array[Array[u32]]
        return result if case_fold[:kind] == C::CASE_FOLD_SIMPLE

        @folds.multi_folds(case_fold, mode).each do |code, codes|
          result << codes if CodeRanges.include?(written, code)
        end
        result
      end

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

      #: (Tree tree, usize i) -> Array[Array[u32]]
      def written_strings(tree, i)
        node = tree.nodes[i]
        return [] unless node.type == C::NODE_TYPE_CHAR_CLASS && node.string_escapes

        complement, e, = outermost(tree, i)
        complement ? [] : strings_of(tree, e, node.charset_mode)
      end

      # A complement has characters only. The items are read in their order,
      # and then the operations from the last, after their children.
      #
      #: (Tree tree, usize e, C::charset_mode_t mode) -> Array[Array[u32]]
      def strings_of(tree, e, mode)
        exprs = tree.exprs
        stop = exprs[e].subtree_end
        results = Array.new(stop - e, []) #: Array[Array[Array[u32]]]
        operations = [] #: Array[usize]
        i = e
        while i < stop
          expr = exprs[i]
          case expr.type
          when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION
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
            if exprs[i].type == C::CLASS_EXPR_UNION then union_of_strings(tree, i, e, results)
            else intersection_of_strings(tree, i, e, results)
            end
        end
        results[0]
      end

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

      #: (Tree tree, usize e, C::charset_mode_t mode) -> Array[Array[u32]]
      def string_codes(tree, e, mode)
        expr = tree.exprs[e]
        case expr.type
        when C::CLASS_EXPR_CHAR_NAME
          kind, codes = @names.char_name(expr.name, expr.name_offset, expr.name_length, mode, true)
          kind == C::CHAR_NAME_SEQUENCE ? [codes] : []
        when C::CLASS_EXPR_STRING
          string = [] #: Array[u32]
          child = e + 1
          while child < expr.subtree_end
            item = tree.exprs[child]
            if item.type == C::CLASS_EXPR_CODE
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

      #: (Tree tree, usize e, C::charset_mode_t mode) -> void
      def check_complements_in(tree, e, mode)
        i = e
        while i < tree.exprs[e].subtree_end
          expr = tree.exprs[i]
          case expr.type
          when C::CLASS_EXPR_COMPLEMENT
            raise PatternError.new(C::ERR_COMPLEMENT_OF_STRINGS, expr.span_offset, expr.span_length) unless strings_of(tree, i + 1, mode).empty?

            i += 1
          when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION then i += 1
          else i = expr.subtree_end
          end
        end
      end

      # Without `ascii_items`, the items defined as ASCII are empty.
      #
      #: (Tree tree, usize e, C::charset_mode_t mode, bool string_escapes, bool ascii_items, bool positive) -> Array[C::range]
      def of_expr(tree, e, mode, string_escapes, ascii_items, positive)
        exprs = tree.exprs
        stop = exprs[e].subtree_end
        results = Array.new(stop - e, []) #: Array[Array[C::range]]
        operations = [] #: Array[usize]
        i = e
        while i < stop
          expr = exprs[i]
          case expr.type
          when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION, C::CLASS_EXPR_COMPLEMENT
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
            if exprs[i].type == C::CLASS_EXPR_COMPLEMENT then CodeRanges.complement(results[i + 1 - e])
            else combine(tree, i, e, results)
            end
        end
        results[0]
      end

      # The union is of the ranges of all the children at once, as one by one
      # each would copy those before it.
      #
      #: (Tree tree, usize i, usize e, Array[Array[C::range]] results) -> Array[C::range]
      def combine(tree, i, e, results)
        union = tree.exprs[i].type == C::CLASS_EXPR_UNION
        result = union ? [] : [0..CodeRanges::MAX_CODE] #: Array[C::range]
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

      #: (Tree tree, usize e, C::charset_mode_t mode, bool string_escapes, bool ascii_items, bool positive) -> Array[C::range]
      def of_item(tree, e, mode, string_escapes, ascii_items, positive)
        expr = tree.exprs[e]
        case expr.type
        when C::CLASS_EXPR_CODE then [expr.code..expr.code]
        when C::CLASS_EXPR_RANGE then range(tree, e, mode, string_escapes)
        when C::CLASS_EXPR_CHAR_TYPE
          return [] if !ascii_items && expr.is_ascii_only

          named(tree, e, positive || expr.is_positive, mode)
        when C::CLASS_EXPR_POSIX_CLASS
          return [] if !ascii_items && (expr.is_ascii_only || expr.posix_class == C::POSIX_CHAR_CLASS_ASCII)

          named(tree, e, positive || expr.is_positive, mode)
        when C::CLASS_EXPR_CHAR_PROP
          _, number = @names.prop(expr.name, expr.name_offset, expr.name_length, mode, false, string_escapes)
          return [] if !ascii_items && number == C::CHAR_PROP_ASCII

          ranges = prop(number, mode)
          positive || expr.is_positive ? ranges : CodeRanges.complement(ranges)
        when C::CLASS_EXPR_CHAR_NAME
          # A named character sequence is a string.
          kind, codes = @names.char_name(expr.name, expr.name_offset, expr.name_length, mode, string_escapes)
          kind == C::CHAR_NAME_CHAR ? [codes[0]..codes[0]] : []
        when C::CLASS_EXPR_STRING then []
        else raise NotImplementedError, "class item #{expr.type}"
        end
      end
    end
  end
end
