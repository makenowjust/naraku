# frozen_string_literal: true

module Naraku
  class Compiler
    # The case folding of the encoding a pattern is compiled for, with the
    # tables made from it kept for the next nodes.
    # @nodoc
    class CaseFolds
      # @rbs!
      #   # @kikyo fields: case_fold mode
      #   type table_key = [C::case_fold_t, C::charset_mode_t]

      # @rbs @enc: C::Encoding
      # @rbs @encoding_cache: C::EncodingCache
      # @rbs @multi_folds: Hash[table_key, Array[Array[u32]]]
      # @rbs @multi_fold_chars: Hash[table_key, Array[Array[u32]]]

      #: (C::Encoding enc, C::EncodingCache encoding_cache) -> void
      def initialize(enc, encoding_cache)
        @enc = enc
        @encoding_cache = encoding_cache
        @multi_folds = {}
        @multi_fold_chars = {}
      end

      #: (u32 code, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold(code, case_fold, mode) = C.encoding_fold(@enc, mode, case_fold, code)

      # Each class is the folded sequence and the codes that fold to it (without
      # `folded[0]` when it is one code), each its length and then its codes.
      # They are the cache's, not copied.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold_classes(case_fold, mode) = C.encoding_fold_classes(@enc, mode, case_fold, @encoding_cache)

      # Each code of the classes and the offset of its class, by code; the
      # cache's, not copied.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def fold_members(case_fold, mode) = Runtime.encoding_fold_members_cached(@enc, mode, case_fold, @encoding_cache)

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def simple_classes(case_fold, mode) = fold_classes(case_fold.merge(kind: C::CASE_FOLD_SIMPLE), mode)

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def simple_members(case_fold, mode) = fold_members(case_fold.merge(kind: C::CASE_FOLD_SIMPLE), mode)

      # The members of the class of `code` in `fold_classes`, `folded[0]` first
      # when it is one code; none if it has no class.
      #
      #: (u32 code, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def class_of(code, case_fold, mode)
        folded = fold(code, case_fold, mode)
        members = [] #: Array[u32]
        members << folded[0] if folded.size == 1
        others = C.encoding_unfold(@enc, mode, case_fold, folded)
        return [] if others.empty?

        others.each { members << it }
        members
      end

      # The index in `members` of `fold_members` of the first member from the
      # index `from` whose code is `code` or more.
      #
      #: (Array[u32] members, usize from, u32 code) -> usize
      def self.first_member(members, from, code)
        count = members.size / 2
        low = from / 2
        high = low
        step = 1 #: usize
        while high < count && members[2 * high] < code
          low = high + 1
          high += step
          step *= 2
        end
        high = count if high > count
        while low < high
          middle = low + ((high - low) / 2)
          if members[2 * middle] < code
            low = middle + 1
          else
            high = middle
          end
        end
        2 * low
      end

      #: (u32 code, C::case_fold_t case_fold, C::charset_mode_t mode) -> bool
      def folded_from_others?(code, case_fold, mode)
        C.encoding_folded_from_others(@enc, mode, case_fold, @encoding_cache, code)
      end

      # The folded sequences of two codes or more of `fold_classes`, each once,
      # in the order of their first members.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def multi_folds(case_fold, mode) = @multi_folds[[case_fold, mode]] ||= multi_folds_of(case_fold, mode)

      # The `folding_to` of each of `multi_folds`.
      #
      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def multi_fold_chars(case_fold, mode)
        @multi_fold_chars[[case_fold, mode]] ||= multi_folds(case_fold, mode).map { folding_to(it, case_fold, mode) }
      end

      #: (Array[u32] folded, C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[u32]
      def folding_to(folded, case_fold, mode)
        codes = [] #: Array[u32]
        return codes if folded.size > C::MAX_FOLD_LEN

        C.encoding_unfold(@enc, mode, case_fold, folded).each { codes << it }
        codes << folded[0] if folded.size == 1 && fold(folded[0], case_fold, mode) == folded
        codes
      end

      private

      #: (C::case_fold_t case_fold, C::charset_mode_t mode) -> Array[Array[u32]]
      def multi_folds_of(case_fold, mode)
        result = [] #: Array[Array[u32]]
        return result if case_fold[:kind] == C::CASE_FOLD_SIMPLE

        classes = fold_classes(case_fold, mode)
        members = fold_members(case_fold, mode)
        added = Array.new(classes.size, false)
        m = 0 #: usize
        while m < members.size
          offset = members[m + 1] #: usize
          m += 2
          next if classes[offset] < 2 || added[offset]

          added[offset] = true
          result << classes[offset + 1, classes[offset]]
        end
        result
      end
    end
  end
end
