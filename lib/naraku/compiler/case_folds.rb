# frozen_string_literal: true

module Naraku
  class Compiler
    # The case folding of the encoding a pattern is compiled for, by a case
    # folding (`Naraku::CaseFold`) and the charset of a mode, with the tables
    # made from it kept for the next nodes.
    class CaseFolds # :nodoc:
      def initialize(enc)
        @enc = enc
        @tables = {}
      end

      # The case folding of `code` (an array of codes).
      def fold(code, case_fold, mode) = @enc.fold(code, case_fold, mode:)

      # The classes of the codes that fold to the same code by the simple case
      # folding (with the locale of `case_fold`): arrays of two codes or more.
      def simple_classes(case_fold, mode)
        table(:simple_classes, case_fold, mode) do
          @enc.fold_classes(case_fold.with(mode: :simple), mode:).map { |folded, codes| [folded[0], *codes].freeze }
        end
      end

      # The codes whose case folding is two codes or more: `{code => folded}`
      # (none by the simple case folding).
      def multi_folds(case_fold, mode)
        table(:multi_folds, case_fold, mode) do
          folds = {}
          each_fold(case_fold, mode) { |code, folded| folds[code] = folded.freeze if folded.size >= 2 }
          folds
        end
      end

      # The codes in the case foldings of the codes that do not fold to
      # themselves. A code of a string after the case folding that is not one
      # of them is read only as the character of the code.
      def folded_from_others(case_fold, mode)
        table(:folded_from_others, case_fold, mode) do
          codes = Set.new
          each_fold(case_fold, mode) { |_, folded| codes.merge(folded) }
          codes
        end
      end

      # The classes of the codes by their case foldings: arrays of two codes
      # or more whose case foldings are the same (a code that folds to itself
      # and is not the case folding of another code is in none).
      def classes(case_fold, mode)
        table(:classes, case_fold, mode) do
          by_folded = Hash.new { |h, k| h[k] = [] }
          each_fold(case_fold, mode) { |code, folded| by_folded[folded] << code }
          by_folded.map do |folded, codes|
            own = folded.size == 1 && fold(folded[0], case_fold, mode) == folded ? [folded[0]] : []
            (own + codes).uniq.freeze
          end
        end
      end

      # The codes whose case folding is `folded`.
      def folding_to(folded, case_fold, mode)
        return [] if folded.size > Encoding::MAX_FOLD_LEN

        codes = @enc.unfold(folded, case_fold, mode:, exact: true).map { it[1] }
        codes << folded[0] if folded.size == 1 && fold(folded[0], case_fold, mode) == folded
        codes
      end

      private

      def table(name, case_fold, mode)
        @tables[[name, case_fold, mode]] ||= yield.freeze
      end

      # Yields `code, folded` for every code whose case folding `folded` is not
      # itself, in the order of the codes (by the classes of case folding of the
      # encoding).
      def each_fold(case_fold, mode, &)
        @enc.fold_classes(case_fold, mode:).flat_map { |folded, codes| codes.map { [it, folded] } }.sort_by(&:first).each(&)
      end
    end
  end
end
