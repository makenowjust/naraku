# frozen_string_literal: true

module Naraku
  class Compiler
    # The sets of characters of the nodes that read one character, as code
    # ranges in the encoding the pattern is compiled for.
    # @nodoc
    class CharSets # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   # @kikyo fields: prop mode
      #   type prop_key = [u32, C::charset_mode_t]
      #
      #   # The sequences are the shorter first.
      #   # @kikyo fields: singles sequences
      #   type char_set = [Array[C::code_range], Array[Array[u32]]]
      #
      #   # `expr` is the set without the outermost complement.
      #   # @kikyo fields: complement expr positive
      #   type outermost = [bool, usize, bool]
      #
      #   # The ranges of the built-in class `key` (`CharSets.builtin_key`),
      #   # or their complement.
      #   # @kikyo fields: key ranges
      #   type builtin = [u32, Array[C::code_range]]
      #
      #   # `key` is of `CharSets.builtin_key`.
      #   # @kikyo fields: key positive
      #   type builtin_key = [u32, bool]

      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @exprs: Array[Runtime::flat_class_expr_t]
      # @rbs @enc: C::Encoding
      # @rbs @encoding_cache: C::EncodingCache
      # @rbs @names: Names
      # @rbs @folds: CaseFolds
      # @rbs @props: Hash[prop_key, Array[C::code_range]]
      # @rbs @builtin_sets: Hash[builtin_key, Array[C::code_range]]
      # @rbs @written: Hash[usize, Array[C::code_range]]
      # @rbs @ignored_case: Hash[usize, char_set]

      # In the counts of `widen`, the members of a class in the set, and
      # whether one of them is in the items or is ASCII.
      MEMBERS = 0x3F #: u8
      BY_ITEMS = 0x40 #: u8
      ASCII_MEMBER = 0x80 #: u8

      # The sets of this many codes or fewer are widened code by code, without
      # the tables of all the classes.
      SMALL_SET = 32 #: u32

      attr_reader :builtins #: Array[builtin]

      # The built-in classes of the same key have the same ranges in an
      # encoding, or their complement.
      #
      #: (C::char_prop_t prop, C::charset_mode_t mode, bool ascii_only) -> u32
      def self.builtin_key(prop, mode, ascii_only)
        key = (prop * 4) + (mode * 2) #: u32
        ascii_only ? key + 1 : key
      end

      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, Names names, CaseFolds folds) -> void
      def initialize(nodes, exprs, enc, encoding_cache, names, folds)
        @nodes = nodes
        @exprs = exprs
        @enc = enc
        @encoding_cache = encoding_cache
        @names = names
        @folds = folds
        @props = {}
        @builtin_sets = {}
        @written = {}
        @ignored_case = {}
        @builtins = []
      end

      # @kikyo c_ext
      #: (C::char_prop_t prop, C::charset_mode_t mode) -> Array[C::code_range]
      def prop(prop, mode)
        @props[[prop, mode]] ||= prop_ranges(prop, mode)
      end

      #: (C::string_prop_t prop, C::charset_mode_t mode) -> Array[Array[u32]]
      def string_prop(prop, mode) = C.encoding_string_prop_strings(@enc, mode, prop, @encoding_cache)

      # @kikyo c_ext
      #: (C::charset_mode_t mode, bool ascii_only) -> Array[C::code_range]
      def word(mode, ascii_only) = of_prop(C::CHAR_PROP_WORD, ascii_only, true, mode)

      # @kikyo c_ext
      #: (usize e, bool positive, C::charset_mode_t mode) -> Array[C::code_range]
      def named(e, positive, mode)
        expr = @exprs[e]
        number = expr[:type] == C::CLASS_EXPR_CHAR_TYPE ? char_type_prop(expr[:char_type]) : posix_bracket_prop(expr[:posix_bracket])
        of_prop(number, expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_ASCII_ONLY), positive, mode)
      end

      # @kikyo c_ext
      #: (usize e, C::charset_mode_t mode, bool string_escapes) -> Array[C::code_range]
      def range(e, mode, string_escapes)
        first = range_end(e + 1, mode, string_escapes)
        last = range_end(@exprs[e + 1][:subtree_end], mode, string_escapes)
        expr = @exprs[e]
        raise PatternError.new(C::ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER, expr[:span_offset], expr[:span_length]) if first > last

        [first..last]
      end

      # Visit in node order so both lowering paths report the same first error.
      #
      #: (Array[Array[C::code_range]] singles, Array[Array[Array[u32]]] sequences) -> void
      def collect_class_sets(singles, sequences)
        @nodes.each_with_index do |node, i|
          type = node[:type]
          next unless node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_CLASS_SETS) && (type == C::NODE_TYPE_CHAR_CLASS || type == C::NODE_TYPE_CHAR_PROP) # rubocop:disable Style/MultipleComparison

          set = ClassSet.of_node(@nodes, @exprs, i, @names, self, @folds)
          singles[i] = set.singles
          sequences[i] = set.sequences
        end
      end

      # Without `i` and `(*class_sets)`; a class also reads its `strings`.
      #
      # @kikyo c_ext
      #: (usize i) -> Array[C::code_range]
      def of_node(i)
        node = @nodes[i]
        case node[:type]
        when C::NODE_TYPE_CHAR_TYPE, C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS
          written_set(node[:expr], node[:charset_mode], node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES))
        else raise ArgumentError, "not a set: #{node[:type]}"
        end
      end

      # The strings that the set operations leave, the shorter first; they take
      # a string as an element (`[\q{ab|c}&&\q{ab}]` has `ab`).
      #
      # @kikyo c_ext
      #: (usize i) -> Array[Array[u32]]
      def strings(i) = by_length(written_strings(i))

      # In the order of the pattern, so that an error is given at the first.
      #
      # @kikyo c_ext
      #: (usize i, bool class_sets) -> void
      def check_names(i, class_sets)
        node = @nodes[i]
        mode = node[:charset_mode]
        string_escapes = node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES)
        e = node[:expr]
        while e < @exprs[node[:expr]][:subtree_end]
          expr = @exprs[e]
          case expr[:type]
          when C::CLASS_EXPR_CHAR_PROP then @names.prop(expr[:name], expr[:name_offset], expr[:name_length], mode, class_sets, string_escapes)
          when C::CLASS_EXPR_CHAR_NAME then @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], mode, string_escapes)
          when C::CLASS_EXPR_RANGE then range(e, mode, string_escapes)
          end
          e = expr[:type] == C::CLASS_EXPR_RANGE ? expr[:subtree_end] : e + 1
        end
      end

      # Without `(*class_sets)`, the set operations work on the characters as
      # written, and the case folding widens the result once, before the
      # outermost complement, which reads no sequences. A character or a string
      # reads the sequences and the characters of the same case folding.
      #
      # @kikyo c_ext
      #: (usize i) -> char_set
      def ignore_case(i) = @ignored_case[i] ||= ignore_case_of(i)

      # The items of the class `i` that have characters of the items before them
      # in the same union, by the characters as written (a string has none), in
      # the order of the expressions.
      #
      #: (usize i) -> Array[usize]
      def duplicates(i)
        node = @nodes[i]
        e = node[:expr]
        found = [] #: Array[usize]
        return found unless operation?(@exprs[e][:type])

        stop = @exprs[e][:subtree_end]
        results = Array.new(stop - e, []) #: Array[Array[C::code_range]]
        k = e
        while k < stop
          expr = @exprs[k]
          if operation?(expr[:type])
            k += 1
          else
            results[k - e] = written_item(k, node[:charset_mode], node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES), node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_CLASS_SETS))
            k = expr[:subtree_end]
          end
        end
        # Nothing reads the set of the class, nor that of its outermost complement.
        top = @exprs[e][:type] == C::CLASS_EXPR_COMPLEMENT ? e + 1 : e
        k = stop
        while k > e
          k -= 1
          next unless operation?(@exprs[k][:type])

          if k > top
            results[k - e] =
              case @exprs[k][:type]
              when C::CLASS_EXPR_COMPLEMENT then CodeRanges.complement(results[k + 1 - e])
              when C::CLASS_EXPR_UNION then checked_union(k, e, results, found)
              else operation_of(k, e, results)
              end
          elsif k == top && @exprs[k][:type] == C::CLASS_EXPR_UNION && !CodeRanges.disjoint?(children_sets(k, e, results))
            overlapping(k, e, results, found)
          end
        end
        found.sort_by! { it }
        found
      end

      # Without `(*class_sets)`, the complements of the class `i` whose sets
      # have strings, in the order of the expressions. Whether a set has strings
      # is decided before the case folding widens it (`[^ß]` under `i` has none).
      #
      #: (usize i) -> Array[usize]
      def complements_of_strings(i)
        node = @nodes[i]
        complements = [] #: Array[usize]
        return complements if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_CLASS_SETS) || !node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES)

        e = node[:expr]
        k = e
        while k < @exprs[e][:subtree_end]
          expr = @exprs[k]
          case expr[:type]
          when C::CLASS_EXPR_COMPLEMENT
            complements << k unless strings_of(k + 1, node[:charset_mode]).empty?
            k += 1
          when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION then k += 1
          else k = expr[:subtree_end]
          end
        end
        complements
      end

      private

      #: (C::class_expr_type_t type) -> bool
      def operation?(type)
        case type
        when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION, C::CLASS_EXPR_DIFFERENCE,
             C::CLASS_EXPR_SYMMETRIC_DIFFERENCE, C::CLASS_EXPR_COMPLEMENT
          true
        else false
        end
      end

      #: (C::class_expr_type_t type) -> bool
      def combined?(type)
        case type
        when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION, C::CLASS_EXPR_COMPLEMENT then true
        else false
        end
      end

      #: (usize i) -> char_set
      def ignore_case_of(i)
        node = @nodes[i]
        mode = node[:charset_mode]
        case_fold = node[:case_fold]
        complement, e, positive = outermost(i)
        written =
          positive ? of_expr(e, mode, node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES), true, true) : written_set(e, mode, node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES))
        widened = widen(written, of_expr(e, mode, node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES), false, positive), case_fold, mode)
        return [CodeRanges.complement(widened), []] if complement

        folded_strings = [] #: Array[Array[u32]]
        written_strings(i).each do |codes|
          folded = [] #: Array[u32]
          codes.each { |code| @folds.fold(code, case_fold, mode).each { folded << it } }
          folded_strings << folded
        end
        sequences = by_length(folded_strings + sequences(written, case_fold, mode))
        singles = [] #: Array[C::code_range]
        sequences.each do |codes|
          next if codes.empty?

          @folds.folding_to(codes, case_fold, mode).each { singles << (it..it) }
        end
        [CodeRanges.union(widened, singles), sequences]
      end

      #: (usize e, C::charset_mode_t mode, bool string_escapes) -> Array[C::code_range]
      def written_set(e, mode, string_escapes) = @written[e] ||= of_expr(e, mode, string_escapes, true, false)

      #: (C::char_prop_t prop, bool ascii_only, bool positive, C::charset_mode_t mode) -> Array[C::code_range]
      def of_prop(prop, ascii_only, positive, mode)
        key = CharSets.builtin_key(prop, mode, ascii_only)
        @builtin_sets[[key, positive]] ||= builtin(key, builtin_set(prop, ascii_only, positive, mode))
      end

      #: (C::char_prop_t prop, bool ascii_only, bool positive, C::charset_mode_t mode) -> Array[C::code_range]
      def builtin_set(prop, ascii_only, positive, mode)
        ranges = prop(prop, mode)
        ranges = CodeRanges.intersection(ranges, prop(C::CHAR_PROP_ASCII, mode)) if ascii_only
        positive ? ranges : CodeRanges.complement(ranges)
      end

      #: (u32 key, Array[C::code_range] ranges) -> Array[C::code_range]
      def builtin(key, ranges)
        @builtins << [key, ranges]
        ranges
      end

      #: (C::char_prop_t prop, C::charset_mode_t mode) -> Array[C::code_range]
      def prop_ranges(prop, mode) = C.encoding_prop_ranges(@enc, mode, prop, @encoding_cache)

      #: (C::char_type_t char_type) -> C::char_prop_t
      def char_type_prop(char_type)
        case char_type
        when C::CHAR_TYPE_WORD then C::CHAR_PROP_WORD
        when C::CHAR_TYPE_DIGIT then C::CHAR_PROP_DIGIT
        when C::CHAR_TYPE_SPACE then C::CHAR_PROP_SPACE
        when C::CHAR_TYPE_HEX_DIGIT then C::CHAR_PROP_XDIGIT
        end
      end

      #: (C::posix_bracket_t posix_bracket) -> C::char_prop_t
      def posix_bracket_prop(posix_bracket)
        case posix_bracket
        when C::POSIX_BRACKET_ALNUM then C::CHAR_PROP_ALNUM
        when C::POSIX_BRACKET_ALPHA then C::CHAR_PROP_ALPHA
        when C::POSIX_BRACKET_BLANK then C::CHAR_PROP_BLANK
        when C::POSIX_BRACKET_CNTRL then C::CHAR_PROP_CNTRL
        when C::POSIX_BRACKET_DIGIT then C::CHAR_PROP_DIGIT
        when C::POSIX_BRACKET_GRAPH then C::CHAR_PROP_GRAPH
        when C::POSIX_BRACKET_LOWER then C::CHAR_PROP_LOWER
        when C::POSIX_BRACKET_PRINT then C::CHAR_PROP_PRINT
        when C::POSIX_BRACKET_PUNCT then C::CHAR_PROP_XPOSIXPUNCT
        when C::POSIX_BRACKET_SPACE then C::CHAR_PROP_SPACE
        when C::POSIX_BRACKET_UPPER then C::CHAR_PROP_UPPER
        when C::POSIX_BRACKET_XDIGIT then C::CHAR_PROP_XDIGIT
        when C::POSIX_BRACKET_ASCII then C::CHAR_PROP_ASCII
        when C::POSIX_BRACKET_WORD then C::CHAR_PROP_WORD
        end
      end

      #: (usize e, C::charset_mode_t mode, bool string_escapes) -> u32
      def range_end(e, mode, string_escapes)
        expr = @exprs[e]
        return expr[:code] unless expr[:type] == C::CLASS_EXPR_CHAR_NAME

        @names.range_end(expr[:name], expr[:name_offset], expr[:name_length], mode, string_escapes)
      end

      #: (usize i) -> outermost
      def outermost(i)
        node = @nodes[i]
        expr = @exprs[node[:expr]]
        case node[:type]
        when C::NODE_TYPE_CHAR_PROP then [!expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_POSITIVE), node[:expr], true]
        when C::NODE_TYPE_CHAR_CLASS then expr[:type] == C::CLASS_EXPR_COMPLEMENT ? [true, node[:expr] + 1, false] : [false, node[:expr], false]
        else raise ArgumentError, "not a set that folds: #{node[:type]}"
        end
      end

      # Across ASCII and the other characters, only by one of `not_ascii_items`.
      # Only the classes that have a member in `written` are read, each once;
      # a class takes four elements or more, so `offset / 4` tells them apart.
      #
      #: (Array[C::code_range] written, Array[C::code_range] not_ascii_items, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[C::code_range]
      def widen(written, not_ascii_items, case_fold, mode)
        return widen_by_codes(written, not_ascii_items, case_fold, mode) if small_set?(written)

        ascii = prop(C::CHAR_PROP_ASCII, mode)
        classes = @folds.simple_classes(case_fold, mode)
        members = @folds.simple_members(case_fold, mode)
        counts = Array.new((classes.size / 4) + 1, 0) #: Array[u8]
        touched = [] #: Array[usize]
        m = 0 #: usize
        item = 0 #: usize
        a = 0 #: usize
        written.each do |range|
          m = CaseFolds.first_member(members, m, range.first)
          while m < members.size && members[m] <= range.last
            code = members[m]
            offset = members[m + 1] #: usize
            m += 2
            item += 1 while item < not_ascii_items.size && not_ascii_items[item].last < code
            a += 1 while a < ascii.size && ascii[a].last < code
            k = offset / 4
            touched << offset if counts[k].zero?
            counts[k] += 1
            counts[k] |= BY_ITEMS if item < not_ascii_items.size && not_ascii_items[item].first <= code
            counts[k] |= ASCII_MEMBER if a < ascii.size && ascii[a].first <= code
          end
        end
        added = [] #: Array[C::code_range]
        touched.each do |offset|
          count = counts[offset / 4]
          folded = offset + 1
          codes = folded + 1
          size = 1 + classes[codes] #: usize
          next if (count & MEMBERS) == size

          k = 0 #: usize
          while k < size
            code = classes[k.zero? ? folded : codes + k]
            k += 1
            next if CodeRanges.include?(written, code)

            added << (code..code) if count.anybits?(BY_ITEMS) || (count.anybits?(ASCII_MEMBER) && CodeRanges.include?(ascii, code))
          end
        end
        CodeRanges.union(written, added)
      end

      #: (Array[C::code_range] written, Array[C::code_range] not_ascii_items, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[C::code_range]
      def widen_by_codes(written, not_ascii_items, case_fold, mode)
        ascii = prop(C::CHAR_PROP_ASCII, mode)
        simple = case_fold.merge(kind: C::CASE_FOLD_SIMPLE)
        added = [] #: Array[C::code_range]
        written.each do |range|
          k = 0 #: u32
          while k <= range.last - range.first
            code = range.first + k
            k += 1
            by_items = CodeRanges.include?(not_ascii_items, code)
            ascii_member = CodeRanges.include?(ascii, code)
            next unless by_items || ascii_member

            @folds.class_of(code, simple, mode).each do |other|
              next if CodeRanges.include?(written, other)

              added << (other..other) if by_items || CodeRanges.include?(ascii, other)
            end
          end
        end
        CodeRanges.union(written, added)
      end

      #: (Array[C::code_range] written) -> bool
      def small_set?(written)
        count = 0 #: u32
        written.each do |range|
          return false if range.last - range.first >= SMALL_SET - count

          count += range.last - range.first + 1
        end
        true
      end

      #: (Array[C::code_range] written, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def sequences(written, case_fold, mode)
        result = [] #: Array[Array[u32]]
        return result if case_fold[:kind] == C::CASE_FOLD_SIMPLE

        if small_set?(written)
          written.each do |range|
            k = 0 #: u32
            while k <= range.last - range.first
              folded = @folds.fold(range.first + k, case_fold, mode)
              k += 1
              result << folded if folded.size >= 2
            end
          end
          return result
        end

        classes = @folds.fold_classes(case_fold, mode)
        members = @folds.fold_members(case_fold, mode)
        m = 0 #: usize
        written.each do |range|
          m = CaseFolds.first_member(members, m, range.first)
          while m < members.size && members[m] <= range.last
            offset = members[m + 1] #: usize
            m += 2
            result << classes[offset + 1, classes[offset]] if classes[offset] >= 2
          end
        end
        result
      end

      #: (Array[Array[u32]] sequences) -> Array[Array[u32]]
      def by_length(sequences)
        return sequences if sequences.size < 2

        unique = sequences.uniq
        order = Array.new(unique.size) { it }
        order.sort_by! { |k| [unique[k].size, k] }
        order.map { unique[it] }
      end

      #: (usize i) -> Array[Array[u32]]
      def written_strings(i)
        node = @nodes[i]
        return [] unless node[:type] == C::NODE_TYPE_CHAR_CLASS && node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES)

        complement, e, = outermost(i)
        complement ? [] : strings_of(e, node[:charset_mode])
      end

      # A complement has characters only.
      #
      #: (usize e, C::charset_mode_t mode) -> Array[Array[u32]]
      def strings_of(e, mode)
        stop = @exprs[e][:subtree_end]
        results = Array.new(stop - e, []) #: Array[Array[Array[u32]]]
        operations = [] #: Array[usize]
        i = e
        while i < stop
          expr = @exprs[i]
          case expr[:type]
          when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION
            operations << i
            i += 1
          else
            results[i - e] = string_codes(i, mode)
            i = expr[:subtree_end]
          end
        end
        k = operations.size
        while k.positive?
          k -= 1
          i = operations[k]
          results[i - e] =
            if @exprs[i][:type] == C::CLASS_EXPR_UNION then union_of_strings(i, e, results)
            else intersection_of_strings(i, e, results)
            end
        end
        results[0]
      end

      #: (usize i, usize e, Array[Array[Array[u32]]] results) -> Array[Array[u32]]
      def union_of_strings(i, e, results)
        list = [] #: Array[Array[u32]]
        child = i + 1
        while child < @exprs[i][:subtree_end]
          results[child - e].each { list << it }
          child = @exprs[child][:subtree_end]
        end
        list.uniq
      end

      #: (usize i, usize e, Array[Array[Array[u32]]] results) -> Array[Array[u32]]
      def intersection_of_strings(i, e, results)
        list = [] #: Array[Array[u32]]
        results[i + 1 - e].each do |codes|
          all = true
          child = @exprs[i + 1][:subtree_end]
          while child < @exprs[i][:subtree_end]
            all = false unless results[child - e].include?(codes)
            child = @exprs[child][:subtree_end]
          end
          list << codes if all
        end
        list
      end

      #: (usize e, C::charset_mode_t mode) -> Array[Array[u32]]
      def string_codes(e, mode)
        expr = @exprs[e]
        case expr[:type]
        when C::CLASS_EXPR_CHAR_NAME
          kind, codes = @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], mode, true)
          kind == C::CHAR_NAME_SEQUENCE ? [codes] : []
        when C::CLASS_EXPR_STRING
          string = [] #: Array[u32]
          child = e + 1
          while child < expr[:subtree_end]
            item = @exprs[child]
            if item[:type] == C::CLASS_EXPR_CODE
              string << item[:code]
            else
              @names.char_name(item[:name], item[:name_offset], item[:name_length], mode, true)[1].each { string << it }
            end
            child = item[:subtree_end]
          end
          [string]
        else []
        end
      end

      # Without `ascii_items`, the items defined as ASCII are empty.
      #
      #: (usize e, C::charset_mode_t mode, bool string_escapes, bool ascii_items, bool positive) -> Array[C::code_range]
      def of_expr(e, mode, string_escapes, ascii_items, positive)
        return of_item(e, mode, string_escapes, ascii_items, positive) unless combined?(@exprs[e][:type])

        stop = @exprs[e][:subtree_end]
        results = Array.new(stop - e, []) #: Array[Array[C::code_range]]
        i = e
        while i < stop
          expr = @exprs[i]
          if combined?(expr[:type])
            i += 1
          else
            results[i - e] = of_item(i, mode, string_escapes, ascii_items, false)
            i = expr[:subtree_end]
          end
        end
        i = stop
        while i > e
          i -= 1
          case @exprs[i][:type]
          when C::CLASS_EXPR_COMPLEMENT then results[i - e] = CodeRanges.complement(results[i + 1 - e])
          when C::CLASS_EXPR_UNION, C::CLASS_EXPR_INTERSECTION then results[i - e] = combine(i, e, results)
          end
        end
        results[0]
      end

      # The union is of all the children at once, as one by one would copy
      # those before each.
      #
      #: (usize i, usize e, Array[Array[C::code_range]] results) -> Array[C::code_range]
      def combine(i, e, results)
        union = @exprs[i][:type] == C::CLASS_EXPR_UNION
        size = 0 #: usize
        child = i + 1
        while union && child < @exprs[i][:subtree_end]
          size += results[child - e].size
          child = @exprs[child][:subtree_end]
        end
        result = union ? Array.new(size, 0..0) : [0..CodeRanges::MAX_CODE] #: Array[C::code_range]
        k = 0 #: usize
        child = i + 1
        while child < @exprs[i][:subtree_end]
          other = results[child - e]
          if union
            other.each do |range|
              result[k] = range
              k += 1
            end
          else
            result = CodeRanges.intersection(result, other)
          end
          child = @exprs[child][:subtree_end]
        end
        union ? CodeRanges.normalize(result) : result
      end

      #: (usize e, C::charset_mode_t mode, bool string_escapes, bool ascii_items, bool positive) -> Array[C::code_range]
      def of_item(e, mode, string_escapes, ascii_items, positive)
        expr = @exprs[e]
        case expr[:type]
        when C::CLASS_EXPR_CODE then [expr[:code]..expr[:code]]
        when C::CLASS_EXPR_RANGE then range(e, mode, string_escapes)
        when C::CLASS_EXPR_CHAR_TYPE
          return [] if !ascii_items && expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_ASCII_ONLY)

          named(e, positive || expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_POSITIVE), mode)
        when C::CLASS_EXPR_POSIX_BRACKET
          return [] if !ascii_items && (expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_ASCII_ONLY) || expr[:posix_bracket] == C::POSIX_BRACKET_ASCII)

          named(e, positive || expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_POSITIVE), mode)
        when C::CLASS_EXPR_CHAR_PROP
          _, number = @names.prop(expr[:name], expr[:name_offset], expr[:name_length], mode, false, string_escapes)
          return [] if !ascii_items && number == C::CHAR_PROP_ASCII

          of_prop(number, false, positive || expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_POSITIVE), mode)
        when C::CLASS_EXPR_CHAR_NAME
          # A named character sequence is a string.
          kind, codes = @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], mode, string_escapes)
          kind == C::CHAR_NAME_CHAR ? [codes[0]..codes[0]] : []
        when C::CLASS_EXPR_STRING then []
        else raise NotImplementedError, "class item #{expr[:type]}"
        end
      end

      #: (usize e, C::charset_mode_t mode, bool string_escapes, bool class_sets) -> Array[C::code_range]
      def written_item(e, mode, string_escapes, class_sets)
        expr = @exprs[e]
        return of_item(e, mode, string_escapes, true, false) unless expr[:type] == C::CLASS_EXPR_CHAR_PROP

        kind, number = @names.prop(expr[:name], expr[:name_offset], expr[:name_length], mode, class_sets, string_escapes)
        return [] unless kind == C::PROP_NAME_CHAR

        of_prop(number, false, expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_POSITIVE), mode)
      end

      # Each child that has characters of those before it is added to `found`.
      #
      #: (usize i, usize e, Array[Array[C::code_range]] results, Array[usize] found) -> Array[C::code_range]
      def checked_union(i, e, results, found)
        union = CodeRanges.disjoint_union(children_sets(i, e, results))
        return union unless union.nil?

        overlapping(i, e, results, found)
      end

      #: (usize i, usize e, Array[Array[C::code_range]] results) -> Array[Array[C::code_range]]
      def children_sets(i, e, results)
        count = 0 #: usize
        child = i + 1
        while child < @exprs[i][:subtree_end]
          count += 1
          child = @exprs[child][:subtree_end]
        end
        child = i + 1
        Array.new(count) do
          set = results[child - e]
          child = @exprs[child][:subtree_end]
          set
        end
      end

      # The union of the children of the union `i`; each child that has
      # characters of those before it is added to `found`.
      #
      #: (usize i, usize e, Array[Array[C::code_range]] results, Array[usize] found) -> Array[C::code_range]
      def overlapping(i, e, results, found)
        before = [] #: Array[C::code_range]
        child = i + 1
        while child < @exprs[i][:subtree_end]
          ranges = results[child - e]
          found << child unless CodeRanges.intersection(before, ranges).empty?
          before = CodeRanges.union(before, ranges)
          child = @exprs[child][:subtree_end]
        end
        before
      end

      #: (usize i, usize e, Array[Array[C::code_range]] results) -> Array[C::code_range]
      def operation_of(i, e, results)
        type = @exprs[i][:type]
        result = results[i + 1 - e]
        child = @exprs[i + 1][:subtree_end]
        while child < @exprs[i][:subtree_end]
          other = results[child - e]
          result =
            case type
            when C::CLASS_EXPR_INTERSECTION then CodeRanges.intersection(result, other)
            when C::CLASS_EXPR_DIFFERENCE then CodeRanges.difference(result, other)
            else CodeRanges.union(CodeRanges.difference(result, other), CodeRanges.difference(other, result))
            end
          child = @exprs[child][:subtree_end]
        end
        result
      end
    end
  end
end
