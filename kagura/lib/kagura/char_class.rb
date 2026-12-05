# frozen_string_literal: true

module Kagura
  # A set of characters read by one node: a character type (`\w`), a
  # property (`\p{Lu}`) or a character class (`[a-z]`), with its rules of the
  # case folding under `i` (without `(*class_sets)`):
  #
  # - The set operations work on the characters as written, and the case
  #   folding widens the result once, at the outermost class. A complement
  #   nested in the class, and `\P{...}` in the class, are the complements of
  #   the characters as written.
  # - The outermost complement (`[^...]`, and `\P{...}` out of a class) is
  #   taken after the widening. It does not read the sequences.
  # - The items defined as ASCII (`\w` and the POSIX brackets limited to
  #   ASCII, `[:ascii:]`, `\p{ASCII}`) do not widen across ASCII and the
  #   other characters by a folding to one character.
  # - A character of the set whose full case folding is two or more
  #   characters (`ß` to `ss`) makes the set read the sequences of the same
  #   folding (`ss`, `SS`, ...), out of a complement.
  # - A string of the set makes it read the characters and the sequences of
  #   the same folding (`\q{ss}` reads `ß`, `ẞ` and `SS`).
  #
  # A character type (`\w`, `\d`, `\s`, `\h`) does not fold.
  #
  # Under `(*string_escapes)`, a class also has strings (`\u{61 62}`,
  # `\q{ab|}`): sequences of two or more characters, or the empty string. The
  # set operations take a string as an element, as a character
  # (`[\q{ab|c}&&\q{ab}]` has `ab`); a complement has characters only. A
  # complement of a set that has a string is an error of the pattern, at the
  # span of the complement: it is decided on the characters and the strings
  # as written, after the set operations (`[^\q{ab|c}&&c]` has none), before
  # the case folding widens the set (`[^ß]` under `i` has none).
  class CharClass
    def initialize(node, sets)
      raise NotImplementedError, 'character classes under (*class_sets)' if node[:class_sets]

      @sets = sets
      @mode = node[:charset_mode]
      @case_fold = node[:case_fold]
      @ignore_case = node[:is_ignore_case] && node[:type] != :char_type
      @complement, @expr = outermost(node)
      check_complements(node[:expr]) if node[:type] == :char_class
    end

    # Whether the set reads the one character `code`.
    def single?(code)
      return false if code.nil?

      member = @ignore_case ? widened?(code) : member?(@expr, code, ascii_items: true)
      member != @complement
    end

    # The sequences the set reads besides its characters (the empty string
    # included): under `i`, as their case foldings; otherwise, as they are.
    def strings
      @strings ||= @ignore_case ? (folded_strings + folded_sequences).uniq : written_strings
    end

    private

    def outermost(node)
      case node[:type]
      when :char_type
        [false, node.merge(type: :char_type)]
      when :char_prop
        [!node[:is_positive], { type: :char_prop, char_prop: node[:char_prop], is_positive: true }]
      when :char_class
        expr = node[:expr]
        expr[:type] == :complement ? [true, expr[:child]] : [false, expr]
      end
    end

    # The case folding of the codes, joined.
    def folded(codes) = codes.flat_map { @sets.fold(it, @case_fold, @mode) }

    # The strings of the set, as arrays of codes: those written in the class
    # that the set operations leave (none in a complement).
    def written_strings
      return [] if @complement

      @written_strings ||= strings_in(@expr).select { string_member?(@expr, it) }.uniq
    end

    # The case foldings of the strings of the set.
    def folded_strings
      @folded_strings ||= written_strings.map { folded(it) }
    end

    # The case foldings of two or more codes of the characters of the set,
    # under the full case folding (none in a complement).
    def folded_sequences
      return [] if @complement || @case_fold.simple?

      @sets.multi_folds(@case_fold, @mode).filter_map do |code, folded|
        folded if member?(@expr, code, ascii_items: true)
      end
    end

    # The character is in the set, or one of the characters of its simple
    # case folding is (across ASCII and the others, only by the items not
    # defined as ASCII), or its case folding is that of a string of the set.
    def widened?(code)
      return true if member?(@expr, code, ascii_items: true)
      return true if folded_strings.include?(folded([code]))

      @sets.simple_fold_class(code, @case_fold, @mode).any? do |other|
        next false if other == code || !member?(@expr, other, ascii_items: true)

        (@sets.ascii?(code, @mode) && @sets.ascii?(other, @mode)) || member?(@expr, other, ascii_items: false)
      end
    end

    # Whether `code` is in the expression. Without `ascii_items`, the items
    # defined as ASCII are empty.
    def member?(expr, code, ascii_items:)
      case expr[:type]
      when :code then code == expr[:code]
      when :range then code.between?(expr[:begin_code], expr[:end_code])
      when :char_type
        return false if !ascii_items && expr[:is_ascii_only]

        @sets.char_type?(code, expr[:char_type], expr[:is_ascii_only], expr[:is_positive], @mode)
      when :posix_class
        return false if !ascii_items && (expr[:is_ascii_only] || expr[:posix_class] == :ascii)

        @sets.posix_class?(code, expr[:posix_class], expr[:is_ascii_only], expr[:is_positive], @mode)
      when :char_prop
        return false if !ascii_items && expr[:char_prop] == CharSets::ASCII

        @sets.has?(code, expr[:char_prop], @mode) == expr[:is_positive]
      when :string then false
      when :union then expr[:children].any? { member?(it, code, ascii_items:) }
      when :intersection then expr[:children].all? { member?(it, code, ascii_items:) }
      when :complement then !member?(expr[:child], code, ascii_items:)
      else raise NotImplementedError, "class item #{expr[:type]}"
      end
    end

    # The strings written in the expression, as arrays of codes.
    def strings_in(expr)
      case expr[:type]
      when :string then [expr[:codes]]
      when :union, :intersection then expr[:children].flat_map { strings_in(it) }
      when :complement then strings_in(expr[:child])
      else []
      end
    end

    # Whether the string `codes` is in the expression.
    def string_member?(expr, codes)
      case expr[:type]
      when :string then codes == expr[:codes]
      when :union then expr[:children].any? { string_member?(it, codes) }
      when :intersection then expr[:children].all? { string_member?(it, codes) }
      else false
      end
    end

    # A complement of a set that has a string is an error of the pattern.
    def check_complements(expr)
      case expr[:type]
      when :complement
        if strings_in(expr[:child]).any? { string_member?(expr[:child], it) }
          raise PatternError.new(Naraku::ErrorCode::COMPLEMENT_OF_STRINGS, expr[:span_offset], expr[:span_length])
        end

        check_complements(expr[:child])
      when :union, :intersection
        expr[:children].each { check_complements(it) }
      end
    end
  end
end
