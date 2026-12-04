# frozen_string_literal: true

module ReferenceMatcher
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
  #
  # A character type (`\w`, `\d`, `\s`, `\h`) does not fold.
  class CharClass
    def initialize(node, sets)
      raise NotImplementedError, 'character classes under (*class_sets)' if node[:class_sets]

      @sets = sets
      @mode = node[:charset_mode]
      @flags = node[:fold_flags]
      @ignore_case = node[:is_ignore_case] && node[:type] != :char_type
      @complement, @expr = outermost(node)
    end

    # Whether the set reads the one character `code`.
    def single?(code)
      return false if code.nil?

      member = @ignore_case ? widened?(code) : member?(@expr, code, ascii_items: true)
      member != @complement
    end

    # The case foldings of the sequences the set reads (empty without `i`).
    def strings
      return [] if !@ignore_case || @complement || @flags.anybits?(Naraku::FOLD_SIMPLE)

      @strings ||= @sets.multi_folds(@flags, @mode).filter_map do |code, folded|
        folded if member?(@expr, code, ascii_items: true)
      end.uniq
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

    # The character is in the set, or one of the characters of its simple
    # case folding is (across ASCII and the others, only by the items not
    # defined as ASCII).
    def widened?(code)
      return true if member?(@expr, code, ascii_items: true)

      @sets.simple_fold_class(code, @flags, @mode).any? do |other|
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
      when :union then expr[:children].any? { member?(it, code, ascii_items:) }
      when :intersection then expr[:children].all? { member?(it, code, ascii_items:) }
      when :complement then !member?(expr[:child], code, ascii_items:)
      else raise NotImplementedError, "class item #{expr[:type]}"
      end
    end
  end
end
