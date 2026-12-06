# frozen_string_literal: true

module Naraku
  # The case folding (`nk_case_fold_t`): its kind, `:full` (the default) or
  # `:simple`, and its locale, `:none` (the default), `:turkic`, `:lithuanian`
  # or `:ascii`.
  CaseFold = Data.define(:kind, :locale)

  class CaseFold
    ##
    # :attr_reader: kind
    #
    # The kind of the case folding (`nk_case_fold_kind_t`): `:full` (the
    # default), the full case folding (with the folds to several codes, such
    # as U+00DF to `ss`), or `:simple`, the simple case folding (one code to
    # one code).

    ##
    # :attr_reader: locale
    #
    # The locale of the case folding (`nk_case_fold_locale_t`): `:none` (the
    # default), no rules of a locale; `:turkic`, the Turkic rules (`I` to
    # U+0131, and U+0130 to `i`), only in the Unicode charset; `:lithuanian`,
    # the same as `:none` (Unicode has the rules of a language only for the
    # Turkic case folding); or `:ascii`, `A`-`Z` to `a`-`z` and no other
    # folds, in both kinds.

    # The kinds of case folding (`nk_case_fold_kind_t`) by their names.
    KINDS = { full: C::CASE_FOLD_FULL, simple: C::CASE_FOLD_SIMPLE }.freeze

    # The locales of case folding (`nk_case_fold_locale_t`) by their names.
    LOCALES = {
      none: C::CASE_FOLD_LOCALE_NONE, turkic: C::CASE_FOLD_LOCALE_TURKIC,
      lithuanian: C::CASE_FOLD_LOCALE_LITHUANIAN, ascii: C::CASE_FOLD_LOCALE_ASCII
    }.freeze
    private_constant :KINDS, :LOCALES

    # A case folding of the kind `kind` (`:full` or `:simple`) and the locale
    # `locale` (`:none`, `:turkic`, `:lithuanian` or `:ascii`). Raises
    # `ArgumentError` for another value.
    def initialize(kind: :full, locale: :none)
      raise ArgumentError, "invalid kind of case folding: #{kind.inspect}" unless KINDS.key?(kind)
      raise ArgumentError, "invalid locale of case folding: #{locale.inspect}" unless LOCALES.key?(locale)

      super
    end

    # Whether the kind is `:simple`.
    def simple? = kind == :simple

    # The default case folding: `:full`, without the rules of a locale
    # (`:none`), as `nk_case_fold_default`.
    DEFAULT = new

    # The case foldings by the values of the C API (by the value of the kind,
    # and then of the locale), and the values of the C API (an
    # `nk_case_fold_t` of `Naraku::C`, `{kind:, locale:}`) by the kinds and the
    # locales.
    FROM_EXT = KINDS.to_h do |kind, kind_value|
      [kind_value, LOCALES.to_h { |locale, locale_value| [locale_value, new(kind:, locale:)] }.freeze]
    end.freeze
    TO_EXT = KINDS.to_h do |kind, kind_value|
      [kind, LOCALES.transform_values { |locale_value| { kind: kind_value, locale: locale_value }.freeze }.freeze]
    end.freeze
    private_constant :FROM_EXT, :TO_EXT

    # From the values of the C API, `{kind:, locale:}` (for `Naraku::C`).
    def self.from_ext(case_fold) = FROM_EXT.fetch(case_fold[:kind]).fetch(case_fold[:locale]) # :nodoc:

    # The case folding as the C API takes it, an `nk_case_fold_t` of
    # `Naraku::C`: `{kind:, locale:}`, the values of `nk_case_fold_kind_t` and
    # of `nk_case_fold_locale_t`. The methods that take a case folding
    # (`case_fold:` of `Naraku::Encoding#fold`, `#unfold`, `#fold_classes`,
    # `Naraku.parse` and `Naraku.parse_light`) call it on the given object.
    def to_ext = TO_EXT.fetch(kind).fetch(locale)
  end
end
