# frozen_string_literal: true

module Kagura
  # Without `(*class_sets)`. Under `i`, the case folding widens the result of
  # the set operations once, before the outermost complement, and the items
  # defined as ASCII do not widen across ASCII by a folding to one character.
  # A complement takes the characters only, and ignores the strings of the set.
  class CharClass
    def initialize(node, sets)
      raise NotImplementedError, 'character classes under (*class_sets)' if CompiledPattern.class_set?(node)

      @sets = sets
      @mode = node.charset_mode
      @case_fold = node.case_fold
      @ignore_case = node.ignore_case? && node.type != :char_type
      @complement, @expr = outermost(node)
    end

    def single?(code)
      return false if code.nil?

      member = @ignore_case ? widened?(code) : member?(@expr, code, ascii_items: true)
      member != @complement
    end

    # Under `i`, as their case foldings.
    def strings
      @strings ||= @ignore_case ? (folded_strings + folded_sequences).uniq : written_strings
    end

    private

    def outermost(node)
      case node.type
      when :char_type
        [false, node]
      when :char_prop
        [!node.positive?, node.with(positive?: true)]
      when :char_class
        expr = node.expr
        expr.type == :complement ? [true, expr.child] : [false, expr]
      end
    end

    def folded(codes) = codes.flat_map { @sets.fold(it, @case_fold, @mode) }

    def written_strings
      return [] if @complement

      @written_strings ||= strings_in(@expr).select { string_member?(@expr, it) }.uniq
    end

    def folded_strings
      @folded_strings ||= written_strings.map { folded(it) }
    end

    def folded_sequences
      return [] if @complement || @case_fold.simple?

      @sets.multi_folds(@case_fold, @mode).filter_map do |code, folded|
        folded if member?(@expr, code, ascii_items: true)
      end
    end

    def widened?(code)
      return true if member?(@expr, code, ascii_items: true)
      return true if folded_strings.include?(folded([code]))

      @sets.simple_fold_class(code, @case_fold, @mode).any? do |other|
        next false if other == code || !member?(@expr, other, ascii_items: true)

        (@sets.ascii?(code, @mode) && @sets.ascii?(other, @mode)) || member?(@expr, other, ascii_items: false)
      end
    end

    # Without `ascii_items`, the items defined as ASCII are empty.
    def member?(expr, code, ascii_items:)
      case expr.type
      when :code then code == expr.code
      when :range then code.between?(expr.begin_code, expr.end_code)
      when :char_type
        return false if !ascii_items && expr.ascii_only?

        @sets.char_type?(code, expr.char_type, expr.ascii_only?, expr.positive?, @mode)
      when :posix_bracket
        return false if !ascii_items && (expr.ascii_only? || expr.posix_bracket == :ascii)

        @sets.posix_bracket?(code, expr.posix_bracket, expr.ascii_only?, expr.positive?, @mode)
      when :char_prop
        return false if !ascii_items && expr.char_prop == CharSets::ASCII

        @sets.has?(code, expr.char_prop, @mode) == expr.positive?
      when :string then false
      when :union then expr.children.any? { member?(it, code, ascii_items:) }
      when :intersection then expr.children.all? { member?(it, code, ascii_items:) }
      when :complement then !member?(expr.child, code, ascii_items:)
      else raise NotImplementedError, "class item #{expr.type}"
      end
    end

    def strings_in(expr)
      case expr.type
      when :string then [expr.codes]
      when :union, :intersection then expr.children.flat_map { strings_in(it) }
      when :complement then strings_in(expr.child)
      else []
      end
    end

    def string_member?(expr, codes)
      case expr.type
      when :string then codes == expr.codes
      when :union then expr.children.any? { string_member?(it, codes) }
      when :intersection then expr.children.all? { string_member?(it, codes) }
      else false
      end
    end
  end
end
