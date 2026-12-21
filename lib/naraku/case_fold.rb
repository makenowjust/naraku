# frozen_string_literal: true

module Naraku
  # The case folding (`nk_case_fold_t`): its kind and its locale.
  # @defgroup case_fold Case folding
  # @group case_fold
  CaseFold = Data.define(
    :kind, #: :full | :simple
    # `:turkic` only in the Unicode charset, `:lithuanian` the same as `:none`,
    # and `:ascii` only `A`-`Z` to `a`-`z`.
    :locale #: :none | :turkic | :lithuanian | :ascii
  )

  class CaseFold
    KINDS = { full: C::CASE_FOLD_FULL, simple: C::CASE_FOLD_SIMPLE }.freeze

    LOCALES = {
      none: C::CASE_FOLD_LOCALE_NONE, turkic: C::CASE_FOLD_LOCALE_TURKIC,
      lithuanian: C::CASE_FOLD_LOCALE_LITHUANIAN, ascii: C::CASE_FOLD_LOCALE_ASCII
    }.freeze
    private_constant :KINDS, :LOCALES

    # Raises `ArgumentError` for an unknown kind or locale.
    #: (?kind: :full | :simple, ?locale: :none | :turkic | :lithuanian | :ascii) -> void
    def initialize(kind: :full, locale: :none)
      raise ArgumentError, "invalid kind of case folding: #{kind.inspect}" unless KINDS.key?(kind)
      raise ArgumentError, "invalid locale of case folding: #{locale.inspect}" unless LOCALES.key?(locale)

      super
    end

    #: () -> bool
    def simple? = kind == :simple

    # The default case folding (`nk_case_fold_default`).
    DEFAULT = new

    FROM_EXT = KINDS.to_h do |kind, kind_value|
      [kind_value, LOCALES.to_h { |locale, locale_value| [locale_value, new(kind:, locale:)] }.freeze]
    end.freeze
    TO_EXT = KINDS.to_h do |kind, kind_value|
      [kind, LOCALES.transform_values { |locale_value| { kind: kind_value, locale: locale_value }.freeze }.freeze]
    end.freeze
    private_constant :FROM_EXT, :TO_EXT

    #: (C::case_fold_t case_fold) -> CaseFold
    def self.from_ext(case_fold) = FROM_EXT.dig(case_fold[:kind], case_fold[:locale])

    #: () -> C::case_fold_t
    def to_ext = TO_EXT.dig(kind, locale)
  end
end
