# frozen_string_literal: true

# The CRuby extension of Naraku, used as the entry point of the tests: the
# extension in C (`ext/naraku`) defines `Naraku::C`, the C API as it is, and
# these files define the API on it.

require 'naraku/naraku'

require_relative 'naraku/encoding'
require_relative 'naraku/error'
require_relative 'naraku/parser'

# Naraku, the regular expression engine, as a CRuby extension (the entry
# point of the tests in Ruby): the parser of the patterns
# (`Naraku::Parser`), the encodings (`Naraku::Encoding`), and the codes and
# the messages of the errors and of the warnings of the C API
# (`Naraku::ErrorCode`, `Naraku::WarningCode`).
module Naraku
  # The names of the categories of the errors (`nk_error_category_t`), by
  # their values.
  ERROR_CATEGORIES = {
    C::ERROR_CATEGORY_SUCCESS => :success, C::ERROR_CATEGORY_RESOURCE => :resource,
    C::ERROR_CATEGORY_INTERNAL => :internal, C::ERROR_CATEGORY_API_MISUSE => :api_misuse,
    C::ERROR_CATEGORY_PATTERN => :pattern, C::ERROR_CATEGORY_LIMIT => :limit, C::ERROR_CATEGORY_INPUT => :input
  }.freeze
  private_constant :ERROR_CATEGORIES

  # :call-seq:
  #   error_message(err) -> string or nil
  #
  # The message of the error of the code `err` (`nk_error_message`).
  def self.error_message(err)
    C.error_message(err)
  end

  # :call-seq:
  #   error_category(code)
  #
  # The category of the error `code` (an Integer,
  # e.g., a value of `Naraku::ErrorCode`), told by the range of the code, as a
  # Symbol: `:success` (0), `:resource`, `:internal`, `:api_misuse`, `:pattern`,
  # `:limit` or `:input` (`nk_error_category`, whose `nk_error_category_t` it
  # names without `NK_ERROR_CATEGORY_`).
  def self.error_category(code)
    ERROR_CATEGORIES[C.error_category(code)]
  end

  # :call-seq:
  #   warning_message(warning) -> string or nil
  #
  # The message of the warning of the code `warning` (`nk_warning_message`).
  def self.warning_message(warning)
    C.warning_message(warning)
  end

  # The mode of the full case folding (`NK_CASE_FOLD_MODE_FULL`), which
  # `Naraku::CaseFold::MODES` names `:full`.
  CASE_FOLD_MODE_FULL = C::CASE_FOLD_MODE_FULL

  # The mode of the simple case folding (`NK_CASE_FOLD_MODE_SIMPLE`), which
  # `Naraku::CaseFold::MODES` names `:simple`.
  CASE_FOLD_MODE_SIMPLE = C::CASE_FOLD_MODE_SIMPLE

  # The locale of the case folding without the rules of a locale
  # (`NK_CASE_FOLD_LOCALE_NONE`), which `Naraku::CaseFold::LOCALES` names
  # `:none`.
  CASE_FOLD_LOCALE_NONE = C::CASE_FOLD_LOCALE_NONE

  # The locale of the case folding by the Turkic rules
  # (`NK_CASE_FOLD_LOCALE_TURKIC`), which `Naraku::CaseFold::LOCALES` names
  # `:turkic`.
  CASE_FOLD_LOCALE_TURKIC = C::CASE_FOLD_LOCALE_TURKIC

  # The locale of the case folding by the Lithuanian rules
  # (`NK_CASE_FOLD_LOCALE_LITHUANIAN`), which `Naraku::CaseFold::LOCALES`
  # names `:lithuanian`.
  CASE_FOLD_LOCALE_LITHUANIAN = C::CASE_FOLD_LOCALE_LITHUANIAN

  # The locale of the case folding of ASCII only
  # (`NK_CASE_FOLD_LOCALE_ASCII`), which `Naraku::CaseFold::LOCALES` names
  # `:ascii`.
  CASE_FOLD_LOCALE_ASCII = C::CASE_FOLD_LOCALE_ASCII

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

    # From the values of the C API, `{mode:, locale:}` (for the extension).
    def self.from_ext(case_fold) = FROM_EXT.fetch(case_fold[:mode]).fetch(case_fold[:locale]) # :nodoc:

    # As the values of the C API, `{mode:, locale:}` (for the extension).
    def to_ext = TO_EXT.fetch(mode).fetch(locale) # :nodoc:
  end
end
