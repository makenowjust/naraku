# frozen_string_literal: true

# The Ruby side of the CRuby extension of Naraku (`ext/naraku`), used as the
# entry point of the tests.

require 'naraku/naraku'

require_relative 'naraku/encoding'
require_relative 'naraku/error'
require_relative 'naraku/parser'

module Naraku
  # The case folding (`nk_case_fold_t`): its mode, `:full` (the default) or
  # `:simple`, and its locale, `:none` (the default), `:turkic`, `:lithuanian`
  # or `:ascii`.
  CaseFold = Data.define(:mode, :locale)

  class CaseFold
    ##
    # :attr_reader: mode
    #
    # The mode of the case folding, a key of `MODES`: `:full` (the default)
    # or `:simple`.

    ##
    # :attr_reader: locale
    #
    # The locale of the case folding, a key of `LOCALES`: `:none` (the
    # default), `:turkic`, `:lithuanian` or `:ascii`.

    # The modes of case folding (`nk_case_fold_mode_t`) by their names:
    # `:full`, the full case folding (with the folds to several codes, such as
    # U+00DF to `ss`), and `:simple`, the simple case folding (one code to one
    # code).
    MODES = { full: CASE_FOLD_MODE_FULL, simple: CASE_FOLD_MODE_SIMPLE }.freeze

    # The locales of case folding (`nk_case_fold_locale_t`) by their names:
    # `:none`, no rules of a locale; `:turkic`, the Turkic rules (`I` to
    # U+0131, and U+0130 to `i`), only in the Unicode charset; `:lithuanian`,
    # the same as `:none` (Unicode has the rules of a language only for the
    # Turkic case folding); and `:ascii`, `A`-`Z` to `a`-`z` and no other
    # folds, in both modes.
    LOCALES = {
      none: CASE_FOLD_LOCALE_NONE, turkic: CASE_FOLD_LOCALE_TURKIC,
      lithuanian: CASE_FOLD_LOCALE_LITHUANIAN, ascii: CASE_FOLD_LOCALE_ASCII
    }.freeze

    # A case folding of the mode `mode` (a key of `MODES`) and the locale
    # `locale` (a key of `LOCALES`). Raises `ArgumentError` for another value.
    def initialize(mode: :full, locale: :none)
      raise ArgumentError, "invalid mode of case folding: #{mode.inspect}" unless MODES.key?(mode)
      raise ArgumentError, "invalid locale of case folding: #{locale.inspect}" unless LOCALES.key?(locale)

      super
    end

    # From the values of the C API (for the extension).
    def self.from_ext(mode, locale) = new(mode: MODES.key(mode), locale: LOCALES.key(locale)) # :nodoc:

    # As the values of the C API, `[mode, locale]` (for the extension).
    def to_ext = [MODES.fetch(mode), LOCALES.fetch(locale)] # :nodoc:

    # Whether the mode is `:simple`.
    def simple? = mode == :simple

    # The default case folding: `:full`, without the rules of a locale
    # (`:none`), as `nk_case_fold_default`.
    DEFAULT = new
  end
end
