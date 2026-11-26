# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the Ruby binding of the scheme API. The scheme API itself is tested
# in C: the expected values in test/cases/scheme*.txt and the invariants in
# test/c/scheme_invariants.c (`rake naraku:test_c`).
class SchemeTest < Minitest::Test
  # The binding names every scheme of `nk_scheme_t`.
  def test_scheme_names
    assert_equal Naraku::Encoding::SCHEME_COUNT, Naraku::Encoding::SCHEMES.size
  end
end
