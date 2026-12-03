# frozen_string_literal: true

# The Ruby side of the CRuby extension of Naraku (`ext/naraku`), used as the
# entry point of the tests.

require 'naraku/naraku'

require_relative 'naraku/encoding'
require_relative 'naraku/error'
require_relative 'naraku/parser'

module Naraku
  def self.parse_fold_flags(options)
    return options[0] if options.length == 1 && options[0].is_a?(Integer)

    flags = FOLD_DEFAULT
    options.each do |option|
      case option
      when :simple
        flags |= FOLD_SIMPLE
      when :turkish_azeri
        flags |= FOLD_TURKISH_AZERI
      when :ascii_only
        flags |= FOLD_ASCII_ONLY
      when :lithuanian
        flags |= FOLD_LITHUANIAN
      else
        raise ArgumentError, "invalid option: #{option}"
      end
    end
    flags
  end
end
