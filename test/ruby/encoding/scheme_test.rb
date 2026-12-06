# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the Ruby binding of the scheme API. The scheme API itself is tested
# in C: the expected values in test/cases/scheme*.txt and the invariants in
# test/c/scheme_invariants.c (`rake test:c`).
class SchemeTest < Minitest::Test
  # The binding names every scheme of `nk_scheme_t`.
  def test_scheme_names
    assert_equal Naraku::Encoding::SCHEME_COUNT, Naraku::Encoding::SCHEMES.size
  end

  # The questions about a byte take 0 to 255, and raise for another value
  # rather than take its low bits (256 is not 0, -1 is not 255).
  def test_byte_range
    utf_16le = Naraku::Encoding::UTF_16LE
    ascii_8bit = Naraku::Encoding::ASCII_8BIT
    assert ascii_8bit.single_byte_char?(0)
    assert ascii_8bit.single_byte_char?(255)
    refute utf_16le.single_byte_char?(255)
    assert utf_16le.can_be_non_first_byte?(0)
    assert utf_16le.can_be_non_first_byte?(255)
    refute ascii_8bit.can_be_non_first_byte?(255)
    [256, -1, 2**64, -(2**64)].each do |byte|
      assert_raises(ArgumentError, byte.to_s) { ascii_8bit.single_byte_char?(byte) }
      assert_raises(ArgumentError, byte.to_s) { utf_16le.can_be_non_first_byte?(byte) }
    end
  end

  SHIFT_JIS_TEXT = "\x82\xA0a\x82\xA0".b
  SHIFT_JIS_HEADS = [0, 0, 2, 3, 3, 5].freeze

  # The heads at all the positions of the text of `cache`, by `enc`.
  def cached_heads(enc, cache) = (0..SHIFT_JIS_TEXT.bytesize).map { enc.char_head_cached(cache, it) }

  # A cache of the heads gives the heads of `char_head`, also to another
  # encoding of the same scheme (Windows-31J has the scheme of Shift_JIS).
  def test_head_cache_of_one_scheme
    cache = Naraku::Encoding::HeadCache.new(SHIFT_JIS_TEXT, 1)
    assert_equal 0, cache.filled_to
    heads = (0..SHIFT_JIS_TEXT.bytesize).map { Naraku::Encoding::SHIFT_JIS.char_head(SHIFT_JIS_TEXT, it) }
    assert_equal SHIFT_JIS_HEADS, heads
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::SHIFT_JIS, cache)
    assert_equal 5, cache.filled_to
    assert_equal :shift_jis, Naraku::Encoding::WINDOWS_31J.scheme
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::WINDOWS_31J, cache)
  end

  # A cache takes the scheme of the encoding that first uses it, and the
  # encodings of the other schemes raise.
  def test_head_cache_of_another_scheme
    cache = Naraku::Encoding::HeadCache.new(SHIFT_JIS_TEXT, 1)
    Naraku::Encoding::SHIFT_JIS.char_head_cached(cache, 1)
    error = assert_raises(ArgumentError) { Naraku::Encoding::EUC_JP.char_head_cached(cache, 1) }
    assert_equal 'the cache is of another scheme', error.message
    assert_raises(ArgumentError) { Naraku::Encoding::UTF_8.char_head_cached(cache, 1) }
    assert_equal 2, Naraku::Encoding::SHIFT_JIS.char_head_cached(cache, 2)
  end

  # A call that raises for its position does not take the scheme.
  def test_head_cache_scheme_after_an_error
    cache = Naraku::Encoding::HeadCache.new(SHIFT_JIS_TEXT, 1)
    assert_raises(ArgumentError) { Naraku::Encoding::UTF_8.char_head_cached(cache, 6) }
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::SHIFT_JIS, cache)
  end
end
