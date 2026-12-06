# frozen_string_literal: true

module Naraku
  class Compiler
    # The case folding of the encoding a pattern is compiled for, by a case
    # folding (`C::case_fold_t`) and the charset of a mode, with the tables
    # made from it kept for the next nodes.
    class CaseFolds # :nodoc:
      # @rbs!
      #   # A case folding and the charset of a mode: the key of the tables.
      #   %a{fields: case_fold mode}
      #   type table_key = [C::case_fold_t, C::charset_mode_t]
      #
      #   # A code whose case folding is two codes or more, and its case
      #   # folding.
      #   %a{fields: code folded}
      #   type multi_fold = [u32, Array[u32]]
      #
      #   # The codes that fold to `folded` (but `folded[0]` when `folded` is
      #   # one code).
      #   %a{fields: folded codes}
      #   type fold_class = [Array[u32], Array[u32]]

      # @rbs @enc: C::Encoding
      # @rbs @fold_classes: Hash[table_key, Array[fold_class]]
      # @rbs @simple_classes: Hash[table_key, Array[Array[u32]]]
      # @rbs @multi_folds: Hash[table_key, Hash[u32, Array[u32]]]
      # @rbs @folded_from_others: Hash[table_key, Set[u32]]
      # @rbs @classes: Hash[table_key, Array[Array[u32]]]

      #: (C::Encoding enc) -> void
      def initialize(enc)
        @enc = enc
        @fold_classes = {}
        @simple_classes = {}
        @multi_folds = {}
        @folded_from_others = {}
        @classes = {}
      end

      # The case folding of `code` (an array of codes).
      #
      #: (u32 code, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold(code, case_fold, mode) = C.encoding_fold(@enc, mode, case_fold, code)

      # The classes of the codes that fold to the same code by the simple case
      # folding (with the locale of `case_fold`): arrays of two codes or more.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def simple_classes(case_fold, mode)
        @simple_classes[[case_fold, mode]] ||= simple_classes_of(case_fold, mode).freeze
      end

      # The codes whose case folding is two codes or more, in the order of the
      # codes: `{code => folded}` (none by the simple case folding).
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Hash[u32, Array[u32]]
      def multi_folds(case_fold, mode)
        @multi_folds[[case_fold, mode]] ||= multi_folds_of(case_fold, mode).freeze
      end

      # The codes in the case foldings of the codes that do not fold to
      # themselves. A code of a string after the case folding that is not one
      # of them is read only as the character of the code.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Set[u32]
      def folded_from_others(case_fold, mode)
        @folded_from_others[[case_fold, mode]] ||= folded_from_others_of(case_fold, mode).freeze
      end

      # The classes of the codes by their case foldings: arrays of two codes
      # or more whose case foldings are the same (a code that folds to itself
      # and is not the case folding of another code is in none).
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def classes(case_fold, mode)
        @classes[[case_fold, mode]] ||= classes_of(case_fold, mode).freeze
      end

      # The codes whose case folding is `folded`.
      #
      #: (Array[u32] folded, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def folding_to(folded, case_fold, mode)
        codes = [] #: Array[u32]
        return codes if folded.size > C::MAX_FOLD_LEN

        C.encoding_unfold_exact(@enc, mode, case_fold, folded).each { codes << it[:code] }
        codes << folded[0] if folded.size == 1 && fold(folded[0], case_fold, mode) == folded
        codes
      end

      private

      # The classes of case folding of the encoding: `[[folded, codes], ...]`,
      # where `codes` are the codes whose case folding is `folded` (without
      # `folded[0]` when `folded` is one code).
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[fold_class]
      def fold_classes(case_fold, mode)
        @fold_classes[[case_fold, mode]] ||= fold_classes_of(case_fold, mode).freeze
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[fold_class]
      def fold_classes_of(case_fold, mode)
        raise C::Error.from_code(C::ERR_INVALID_CASE_FOLD) unless C.case_fold_valid(case_fold)

        # The number of the elements of all the classes, and then the classes,
        # each the folded sequence and the codes that fold to it, each its
        # length and then its codes.
        total, _elements = C.encoding_fold_classes(@enc, mode, case_fold, 0)
        _total, elements = C.encoding_fold_classes(@enc, mode, case_fold, total)
        classes = [] #: Array[fold_class]
        i = 0 #: usize
        while i < elements.size
          folded_len = elements[i] #: usize
          folded = elements[i + 1, folded_len]
          i += 1 + folded_len
          codes_len = elements[i] #: usize
          codes = elements[i + 1, codes_len]
          i += 1 + codes_len
          classes << [folded, codes]
        end
        classes
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def simple_classes_of(case_fold, mode)
        classes = [] #: Array[Array[u32]]
        # The C has no `map` (kikyo/README.md).
        fold_classes(case_fold.merge(kind: C::CASE_FOLD_SIMPLE), mode).each do |folded, codes| # rubocop:disable Style/MapIntoArray
          classes << ([folded[0]] + codes).freeze
        end
        classes
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Hash[u32, Array[u32]]
      def multi_folds_of(case_fold, mode)
        folds = [] #: Array[multi_fold]
        fold_classes(case_fold, mode).each do |folded, codes|
          next if folded.size < 2

          codes.each { folds << [it, folded.freeze] }
        end
        folds.sort_by!(&:first)
        result = {} #: Hash[u32, Array[u32]]
        folds.each { |code, folded| result[code] = folded }
        result
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Set[u32]
      def folded_from_others_of(case_fold, mode)
        codes = Set.new #: Set[u32]
        fold_classes(case_fold, mode).each { |folded, others| codes.merge(folded) unless others.empty? }
        codes
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def classes_of(case_fold, mode)
        classes = [] #: Array[Array[u32]]
        fold_classes(case_fold, mode).each do |folded, codes|
          own = folded.size == 1 && fold(folded[0], case_fold, mode) == folded ? [folded[0]] : [] #: Array[u32]
          classes << (own + codes).freeze if own.size + codes.size >= 2
        end
        classes
      end
    end
  end
end
