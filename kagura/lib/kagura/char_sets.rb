# frozen_string_literal: true

module Kagura
  class CharSets
    PROPS = {
      word: 'Word', digit: 'Digit', space: 'Space', hex_digit: 'XDigit',
      alnum: 'Alnum', alpha: 'Alpha', blank: 'Blank', cntrl: 'Cntrl', graph: 'Graph', lower: 'Lower',
      print: 'Print', punct: 'XPosixPunct', upper: 'Upper', xdigit: 'XDigit', ascii: 'ASCII'
    }.transform_values { Naraku::Encoding.prop_lookup(it) }.freeze

    ASCII = PROPS.fetch(:ascii)

    def initialize(enc)
      @enc = enc
      @multi_folds = {}
    end

    def has?(code, prop, mode)
      !code.nil? && @enc.has?(code, prop, mode:)
    end

    def ascii?(code, mode)
      has?(code, ASCII, mode)
    end

    def char_type?(code, char_type, is_ascii_only, is_positive, mode)
      return false if code.nil?

      member = has?(code, PROPS.fetch(char_type), mode) && (!is_ascii_only || ascii?(code, mode))
      member == is_positive
    end

    def posix_class?(code, posix_class, is_ascii_only, is_positive, mode)
      return false if code.nil?

      member = has?(code, PROPS.fetch(posix_class), mode) && (!is_ascii_only || ascii?(code, mode))
      member == is_positive
    end

    def fold(code, case_fold, mode)
      @enc.fold(code, case_fold:, mode:)
    end

    # The codes that one character of the pattern matches under `i`.
    def simple_fold_class(code, case_fold, mode)
      simple = case_fold.with(kind: :simple)
      folded = fold(code, simple, mode)
      return [code] unless folded.size == 1

      ([code, folded[0]] + @enc.unfold(folded, case_fold: simple, mode:).filter_map { it.code if it.folded_len == 1 }).uniq
    end

    def unfold_exact(folded, case_fold, mode)
      @enc.unfold(folded, case_fold:, mode:, exact: true).map(&:code)
    end

    def string_prop_strings(string_prop, mode)
      (@string_props ||= {})[[string_prop, mode]] ||= @enc.string_prop_strings(string_prop, mode:)
    end

    # The codes whose full case folding is two or more codes.
    def multi_folds(case_fold, mode)
      @multi_folds[[case_fold, mode]] ||= @enc.fold_classes(case_fold:, mode:)
                                              .select { it.folded.size >= 2 }
                                              .flat_map { |fold_class| fold_class.codes.map { [it, fold_class.folded] } }
                                              .sort_by(&:first).to_h
    end
  end
end
