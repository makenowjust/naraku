# frozen_string_literal: true

module Naraku
  # The case folding (`nk_case_fold_t`): its mode, `:full` (the default) or
  # `:simple`, and its locale, `:none` (the default), `:turkic`, `:lithuanian`
  # or `:ascii`.
  CaseFold = Data.define(:mode, :locale)

  class CaseFold
    ##
    # :attr_reader: mode
    #
    # The mode of the case folding (`nk_case_fold_mode_t`): `:full` (the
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
    # folds, in both modes.

    # The modes of case folding (`nk_case_fold_mode_t`) by their names.
    MODES = { full: C::CASE_FOLD_MODE_FULL, simple: C::CASE_FOLD_MODE_SIMPLE }.freeze

    # The locales of case folding (`nk_case_fold_locale_t`) by their names.
    LOCALES = {
      none: C::CASE_FOLD_LOCALE_NONE, turkic: C::CASE_FOLD_LOCALE_TURKIC,
      lithuanian: C::CASE_FOLD_LOCALE_LITHUANIAN, ascii: C::CASE_FOLD_LOCALE_ASCII
    }.freeze
    private_constant :MODES, :LOCALES

    # A case folding of the mode `mode` (`:full` or `:simple`) and the locale
    # `locale` (`:none`, `:turkic`, `:lithuanian` or `:ascii`). Raises
    # `ArgumentError` for another value.
    def initialize(mode: :full, locale: :none)
      raise ArgumentError, "invalid mode of case folding: #{mode.inspect}" unless MODES.key?(mode)
      raise ArgumentError, "invalid locale of case folding: #{locale.inspect}" unless LOCALES.key?(locale)

      super
    end

    # Whether the mode is `:simple`.
    def simple? = mode == :simple

    # The default case folding: `:full`, without the rules of a locale
    # (`:none`), as `nk_case_fold_default`.
    DEFAULT = new

    # The case foldings by the values of the C API (by the value of the mode,
    # and then of the locale), and the values of the C API (an
    # `nk_case_fold_t` of `Naraku::C`, `{mode:, locale:}`) by the modes and the
    # locales.
    FROM_EXT = MODES.to_h do |mode, mode_value|
      [mode_value, LOCALES.to_h { |locale, locale_value| [locale_value, new(mode:, locale:)] }.freeze]
    end.freeze
    TO_EXT = MODES.to_h do |mode, mode_value|
      [mode, LOCALES.transform_values { |locale_value| { mode: mode_value, locale: locale_value }.freeze }.freeze]
    end.freeze
    private_constant :FROM_EXT, :TO_EXT

    # From the values of the C API, `{mode:, locale:}` (for `Naraku::C`).
    def self.from_ext(case_fold) = FROM_EXT.fetch(case_fold[:mode]).fetch(case_fold[:locale]) # :nodoc:

    # As the values of the C API, `{mode:, locale:}` (for `Naraku::C`).
    def to_ext = TO_EXT.fetch(mode).fetch(locale) # :nodoc:
  end
end
