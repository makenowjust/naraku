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
    MODES = { full: CASE_FOLD_MODE_FULL, simple: CASE_FOLD_MODE_SIMPLE }.freeze
    LOCALES = {
      none: CASE_FOLD_LOCALE_NONE, turkic: CASE_FOLD_LOCALE_TURKIC,
      lithuanian: CASE_FOLD_LOCALE_LITHUANIAN, ascii: CASE_FOLD_LOCALE_ASCII
    }.freeze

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

    DEFAULT = new
  end
end
