# frozen_string_literal: true

module Unicode
  # The version of Unicode of the Unicode charset: the generators read the UCD
  # of this version (`ruby tools/download_ucd.rb VERSION` puts it in
  # data/unicode/VERSION).
  VERSION = '18.0.0'

  # The older versions of Unicode that the Unicode charset answers for (only
  # whether a code is uppercase or titlecase, for the parsers of older versions
  # of Ruby): the versions of Ruby 3.3 and later use Unicode 15.0.0 and later.
  # Their UCD is in data/unicode/VERSION too.
  OLDER_VERSIONS = %w[15.0.0 15.1.0 16.0.0 17.0.0].freeze
end
