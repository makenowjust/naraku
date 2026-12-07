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

      # @rbs @enc: C::Encoding
      # @rbs @encoding_cache: C::EncodingCache
      # @rbs @multi_folds: Hash[table_key, Hash[u32, Array[u32]]]
      # @rbs @classes: Hash[table_key, Array[Array[u32]]]

      # The case folding of `enc`, whose classes of case folding are kept in
      # `encoding_cache` (of the compilation).
      #
      #: (C::Encoding enc, C::EncodingCache encoding_cache) -> void
      def initialize(enc, encoding_cache)
        @enc = enc
        @encoding_cache = encoding_cache
        @multi_folds = {}
        @classes = {}
      end

      # The case folding of `code` (an array of codes).
      #
      #: (u32 code, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold(code, case_fold, mode) = C.encoding_fold(@enc, mode, case_fold, code)

      # The classes of case folding of the simple case folding (with the
      # locale of `case_fold`), as `fold_classes` gives them: each the folded
      # code and the codes that fold to it.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def simple_classes(case_fold, mode) = fold_classes(case_fold.merge(kind: C::CASE_FOLD_SIMPLE), mode)

      # The codes whose case folding is two codes or more, in the order of the
      # codes: `{code => folded}` (none by the simple case folding).
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Hash[u32, Array[u32]]
      def multi_folds(case_fold, mode)
        @multi_folds[[case_fold, mode]] ||= multi_folds_of(case_fold, mode).freeze
      end

      # Whether `code` is in the case folding of a code that does not fold to
      # itself. A code of a string after the case folding that is not is read
      # only as the character of the code.
      #
      #: (u32 code, C::case_fold_t case_fold, C::charset_mode_t mode) -> bool
      def folded_from_others?(code, case_fold, mode)
        C.encoding_folded_from_others_cached(@enc, mode, case_fold, @encoding_cache, code)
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

      # The classes of case folding of the encoding
      # (`C.encoding_fold_classes_cached`): one after another, each the folded
      # sequence and the codes that fold to it (without `folded[0]` when
      # `folded` is one code), each its length and then its codes. They are
      # those of the cache, not copied.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold_classes(case_fold, mode) = C.encoding_fold_classes_cached(@enc, mode, case_fold, @encoding_cache)

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Hash[u32, Array[u32]]
      def multi_folds_of(case_fold, mode)
        folds = [] #: Array[multi_fold]
        elements = fold_classes(case_fold, mode)
        i = 0 #: usize
        while i < elements.size
          codes = codes_at(elements, i)
          if elements[i] >= 2
            folded = elements[i + 1, elements[i]].freeze
            elements[codes].times { folds << [elements[codes + 1 + it], folded] }
          end
          i = next_class(elements, i)
        end
        folds.sort_by!(&:first)
        result = {} #: Hash[u32, Array[u32]]
        folds.each { |code, folded| result[code] = folded }
        result
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def classes_of(case_fold, mode)
        classes = [] #: Array[Array[u32]]
        elements = fold_classes(case_fold, mode)
        i = 0 #: usize
        while i < elements.size
          codes = codes_at(elements, i)
          # A folded sequence of one code is in the class of the codes that
          # fold to it.
          own = elements[i] == 1
          count = elements[codes] #: usize
          count += 1 if own
          if count >= 2
            members = [] #: Array[u32]
            members << elements[i + 1] if own
            elements[codes].times { members << elements[codes + 1 + it] }
            classes << members.freeze
          end
          i = next_class(elements, i)
        end
        classes
      end

      # The index of the length of the codes of the class at `i` of the
      # classes `elements` (`fold_classes`), after its folded sequence.
      #
      #: (Array[u32] elements, usize i) -> usize
      def codes_at(elements, i) = i + 1 + elements[i]

      # The index of the class after the class at `i` of the classes
      # `elements` (`fold_classes`).
      #
      #: (Array[u32] elements, usize i) -> usize
      def next_class(elements, i) = codes_at(elements, i) + 1 + elements[codes_at(elements, i)]
    end
  end
end
