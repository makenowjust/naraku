# frozen_string_literal: true

module Unicode
  VERSION = '18.0.0'

  # The older versions for which the Unicode charset answers only whether a
  # code is uppercase or titlecase, for the parsers of Ruby 3.3 and later.
  OLDER_VERSIONS = %w[15.0.0 15.1.0 16.0.0 17.0.0].freeze
end
