# frozen_string_literal: true

# The test helper for the CRuby extension (`ext/naraku`).
#
# The tests ask the same CRuby process for the expected results, so they must
# run on the reference Ruby. Run them with `rake naraku:test_cruby`.

require_relative '../tools/reference_ruby'

unless RUBY_VERSION == REFERENCE_RUBY_VERSION
  abort "Naraku's tests compare with the reference Ruby #{REFERENCE_RUBY_VERSION}, " \
        "but this is Ruby #{RUBY_VERSION}. Run them with the reference Ruby, e.g. " \
        "`REFERENCE_RUBY=\"mise exec ruby@#{REFERENCE_RUBY_VERSION} -- ruby\" rake naraku:test_cruby`."
end

require 'naraku'
require 'minitest/autorun'

# The parser tests were written for Mtest (mruby). It is the same API.
module Mtest
  Test = Minitest::Test
end
