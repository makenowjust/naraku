# frozen_string_literal: true

module Naraku
  # The case folding (`nk_case_fold_t`): its kind and its locale.
  CaseFold = Data.define(:kind, :locale)

  class CaseFold
    ##
    # :attr_reader: kind
    #
    # The kind of the case folding (`nk_case_fold_kind_t`): `:full` (the
    # default), with the folds to several codes, or `:simple`, one code to one
    # code.

    ##
    # :attr_reader: locale
    #
    # The locale of the case folding (`nk_case_fold_locale_t`): `:none` (the
    # default); `:turkic`, the Turkic rules, only in the Unicode charset;
    # `:lithuanian`, the same as `:none`, as Unicode has no rules for it; or
    # `:ascii`, `A`-`Z` to `a`-`z` and no other folds.

    KINDS = { full: C::CASE_FOLD_FULL, simple: C::CASE_FOLD_SIMPLE }.freeze

    LOCALES = {
      none: C::CASE_FOLD_LOCALE_NONE, turkic: C::CASE_FOLD_LOCALE_TURKIC,
      lithuanian: C::CASE_FOLD_LOCALE_LITHUANIAN, ascii: C::CASE_FOLD_LOCALE_ASCII
    }.freeze
    private_constant :KINDS, :LOCALES

    # Raises `ArgumentError` for an unknown kind or locale.
    def initialize(kind: :full, locale: :none)
      raise ArgumentError, "invalid kind of case folding: #{kind.inspect}" unless KINDS.key?(kind)
      raise ArgumentError, "invalid locale of case folding: #{locale.inspect}" unless LOCALES.key?(locale)

      super
    end

    # Whether the kind is `:simple`.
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

    def self.from_ext(case_fold) = FROM_EXT.fetch(case_fold[:kind]).fetch(case_fold[:locale])

    def to_ext = TO_EXT.fetch(kind).fetch(locale)
  end
end
