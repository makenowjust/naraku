# frozen_string_literal: true

# The test helper. The tests load Naraku through the CRuby extension
# (`ext/naraku`, built by `rake naraku:build_ext`) and check the results
# against expected values and invariants. Any Ruby that can build the
# extension can run them.

require 'naraku'
require 'minitest/autorun'
