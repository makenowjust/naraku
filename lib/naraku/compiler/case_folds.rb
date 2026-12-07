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
      # @rbs @fold_classes: Hash[table_key, Array[u32]]
      # @rbs @simple_classes: Hash[table_key, Array[u32]]
      # @rbs @multi_folds: Hash[table_key, Hash[u32, Array[u32]]]
      # @rbs @folded_from_others: Hash[table_key, Array[u32]]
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
      # folding (with the locale of `case_fold`), of two codes or more, one
      # after another: each its number of codes, and then its codes.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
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
      # themselves, sorted. A code of a string after the case folding that is
      # not one of them is read only as the character of the code.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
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

      # The classes of case folding of the encoding, as
      # `C.encoding_fold_classes` gives them: one after another, each the
      # folded sequence and the codes that fold to it (without `folded[0]`
      # when `folded` is one code), each its length and then its codes.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold_classes(case_fold, mode)
        @fold_classes[[case_fold, mode]] ||= fold_classes_of(case_fold, mode).freeze
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold_classes_of(case_fold, mode)
        raise C::Error.from_code(C::ERR_INVALID_CASE_FOLD) unless C.case_fold_valid(case_fold)

        total, _elements = C.encoding_fold_classes(@enc, mode, case_fold, 0)
        _total, elements = C.encoding_fold_classes(@enc, mode, case_fold, total)
        elements
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def simple_classes_of(case_fold, mode)
        elements = fold_classes(case_fold.merge(kind: C::CASE_FOLD_SIMPLE), mode)
        # A class has the first code of its folded sequence where the elements
        # have the length and the codes of the sequence.
        size = elements.size
        i = 0 #: usize
        while i < elements.size
          size -= elements[i]
          i = next_class(elements, i)
        end
        classes = Array.new(size, 0) #: Array[u32]
        k = 0 #: usize
        i = 0
        while i < elements.size
          codes = codes_at(elements, i)
          classes[k] = elements[codes] + 1
          classes[k + 1] = elements[i + 1]
          elements[codes].times { classes[k + 2 + it] = elements[codes + 1 + it] }
          k += 2
          k += elements[codes]
          i = next_class(elements, i)
        end
        classes
      end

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

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def folded_from_others_of(case_fold, mode)
        codes = [] #: Array[u32]
        elements = fold_classes(case_fold, mode)
        i = 0 #: usize
        while i < elements.size
          at = codes_at(elements, i)
          elements[i].times { codes << elements[i + 1 + it] } unless elements[at].zero?
          i = next_class(elements, i)
        end
        codes.sort_by! { it }
        # The repeated codes dropped.
        size = 0 #: usize
        k = 0 #: usize
        while k < codes.size
          unless size.positive? && codes[size - 1] == codes[k]
            codes[size] = codes[k]
            size += 1
          end
          k += 1
        end
        codes.pop while codes.size > size
        codes
      end

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def classes_of(case_fold, mode)
        classes = [] #: Array[Array[u32]]
        elements = fold_classes(case_fold, mode)
        i = 0 #: usize
        while i < elements.size
          codes = codes_at(elements, i)
          own = elements[i] == 1 && fold(elements[i + 1], case_fold, mode) == [elements[i + 1]]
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
