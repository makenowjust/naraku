# frozen_string_literal: true

module Naraku
  class Compiler
    # The sets of characters of the nodes that read one character (character
    # types, properties, character classes), as code ranges
    # (`CodeRanges`) in the encoding the pattern is compiled for.
    class CharSets # :nodoc:
      PROPS = {
        word: 'Word', digit: 'Digit', space: 'Space', hex_digit: 'XDigit',
        alnum: 'Alnum', alpha: 'Alpha', blank: 'Blank', cntrl: 'Cntrl', graph: 'Graph', lower: 'Lower',
        print: 'Print', punct: 'XPosixPunct', upper: 'Upper', xdigit: 'XDigit', ascii: 'ASCII'
      }.transform_values { Encoding.char_prop(it) }.freeze

      ASCII = PROPS.fetch(:ascii)

      def initialize(enc, names, folds, errors)
        @enc = enc
        @names = names
        @folds = folds
        @errors = errors
        @props = {}
      end

      # The codes of the property `prop` in the charset of `mode`.
      def prop(prop, mode)
        @props[[prop, mode]] ||= CodeRanges.from_ruby_ranges(@enc.prop_ranges(prop, mode:)).freeze
      end

      # The word characters, of ASCII only with `ascii_only` (`\b`, `\B`).
      def word(mode, ascii_only)
        named(:word, ascii_only, true, mode)
      end

      # A character type or a POSIX bracket: the codes of its property, of
      # ASCII only with `ascii_only`, or the others when it is negated.
      def named(name, ascii_only, positive, mode)
        ranges = prop(PROPS.fetch(name), mode)
        ranges = CodeRanges.intersection(ranges, prop(ASCII, mode)) if ascii_only
        positive ? ranges : CodeRanges.complement(ranges)
      end

      # The codes of a range of a class (`string_escapes` of the class).
      def range(expr, mode, string_escapes)
        first = expr[:begin_name] ? named_end(expr, :begin, mode, string_escapes) : expr[:begin_code]
        last = expr[:end_name] ? named_end(expr, :end, mode, string_escapes) : expr[:end_code]
        @errors.raise_at(ErrorCode::CHAR_CLASS_RANGE_OUT_OF_ORDER, expr[:span_offset], expr[:span_length]) if first > last
        [[first, last]]
      end

      # The character of the end `which` (`:begin` or `:end`) of a range,
      # given by `\N{...}`.
      def named_end(expr, which, mode, string_escapes)
        @names.range_end(expr[:"#{which}_name"], expr[:"#{which}_name_offset"], expr[:"#{which}_name_length"], mode,
                         string_escapes)
      end

      # The set of a node that reads one character, without `i` (or a
      # character type, which does not fold) and `(*class_sets)`.
      def of_node(node)
        mode = node[:charset_mode]
        case node[:type]
        when :char_type then named(node[:char_type], node[:is_ascii_only], node[:is_positive], mode)
        when :char_prop
          _, number = @names.prop(node[:name], node[:name_offset], node[:name_length], mode, false, node[:string_escapes])
          ranges = prop(number, mode)
          node[:is_positive] ? ranges : CodeRanges.complement(ranges)
        when :char_class then of_expr(node[:expr], mode, node[:string_escapes])
        else raise ArgumentError, "not a set: #{node[:type]}"
        end
      end

      # The set of a node that reads one character under `i` (a property or a
      # character class, without `(*class_sets)`): the characters it reads,
      # and the case foldings of the sequences of two characters or more it
      # also reads, the shortest first.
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
      def ignore_case(node)
        mode = node[:charset_mode]
        case_fold = node[:case_fold]
        complement, expr = outermost(node)
        written = of_expr(expr, mode, node[:string_escapes])
        widened = widen(written, of_expr(expr, mode, node[:string_escapes], ascii_items: false), case_fold, mode)
        return [CodeRanges.complement(widened), []] if complement

        sequences = sequences(written, case_fold, mode)
        singles = sequences.flat_map { @folds.folding_to(it, case_fold, mode) }
        [CodeRanges.union(widened, singles.map { [it, it] }), sequences]
      end

      private

      # Whether the outermost set is a complement, and the expression of the
      # set without it.
      def outermost(node)
        case node[:type]
        when :char_prop then [!node[:is_positive], node.merge(is_positive: true)]
        when :char_class
          expr = node[:expr]
          expr[:type] == :complement ? [true, expr[:child]] : [false, expr]
        else raise ArgumentError, "not a set that folds: #{node[:type]}"
        end
      end

      # The characters of `written`, and those whose simple case folding is
      # that of one of them: across ASCII and the other characters, only by
      # one of `not_ascii_items` (the set without the items defined as ASCII).
      def widen(written, not_ascii_items, case_fold, mode)
        ascii = prop(ASCII, mode)
        added = []
        @folds.simple_classes(case_fold, mode).each do |codes|
          members = codes.select { CodeRanges.include?(written, it) }
          next if members.empty? || members.size == codes.size

          (codes - members).each do |code|
            ascii_code = CodeRanges.include?(ascii, code)
            widens = members.any? do |other|
              CodeRanges.include?(not_ascii_items, other) || (ascii_code && CodeRanges.include?(ascii, other))
            end
            added << [code, code] if widens
          end
        end
        CodeRanges.union(written, added)
      end

      # The case foldings of two codes or more of the characters of `written`,
      # the shortest first.
      def sequences(written, case_fold, mode)
        return [] if case_fold.simple?

        folded = @folds.multi_folds(case_fold, mode).filter_map do |code, codes|
          codes if CodeRanges.include?(written, code)
        end
        folded.uniq.each_with_index.sort_by { |codes, i| [codes.size, i] }.map(&:first)
      end

      # The characters of the expression of a class (`string_escapes` of the
      # class). Without `ascii_items`, the items defined as ASCII are empty.
      def of_expr(expr, mode, string_escapes, ascii_items: true)
        case expr[:type]
        when :code then [[expr[:code], expr[:code]]]
        when :range then range(expr, mode, string_escapes)
        when :char_type
          return CodeRanges::EMPTY if !ascii_items && expr[:is_ascii_only]

          named(expr[:char_type], expr[:is_ascii_only], expr[:is_positive], mode)
        when :posix_class
          return CodeRanges::EMPTY if !ascii_items && (expr[:is_ascii_only] || expr[:posix_class] == :ascii)

          named(expr[:posix_class], expr[:is_ascii_only], expr[:is_positive], mode)
        when :char_prop
          _, number = @names.prop(expr[:name], expr[:name_offset], expr[:name_length], mode, false, string_escapes)
          return CodeRanges::EMPTY if !ascii_items && number == ASCII

          ranges = prop(number, mode)
          expr[:is_positive] ? ranges : CodeRanges.complement(ranges)
        when :char_name
          kind, codes = @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], mode, string_escapes)
          raise NotImplementedError, 'named character sequences in a class' if kind == :sequence

          [[codes[0], codes[0]]]
        when :union
          expr[:children].map { of_expr(it, mode, string_escapes, ascii_items:) }
                         .reduce(CodeRanges::EMPTY) { |a, b| CodeRanges.union(a, b) }
        when :intersection
          expr[:children].map { of_expr(it, mode, string_escapes, ascii_items:) }
                         .reduce(CodeRanges::ALL) { |a, b| CodeRanges.intersection(a, b) }
        when :complement then CodeRanges.complement(of_expr(expr[:child], mode, string_escapes, ascii_items:))
        else raise NotImplementedError, "class item #{expr[:type]}"
        end
      end
    end
  end
end
