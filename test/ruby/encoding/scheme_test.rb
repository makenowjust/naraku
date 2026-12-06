# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the API in Ruby of the scheme API. The scheme API itself is tested
# in C: the expected values in test/cases/scheme*.txt and the invariants in
# test/c/scheme_invariants.c (`rake test:c`).
class SchemeTest < Minitest::Test
  # Every scheme of `nk_scheme_t` has its name, which an encoding of it gives.
  def test_scheme_names
    encodings = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding)
    schemes = encodings.to_h { [Naraku::C.encoding_t(it.c_encoding)[:scheme], it.scheme] }
    assert_equal (0...Naraku::C::SCHEME_COUNT).to_a, schemes.keys.sort
    assert_equal schemes.size, schemes.values.uniq.size
    schemes.each do |value, name|
      assert_equal value, Naraku::C.const_get(:"SCHEME_#{name.upcase}"), name
    end
  end

  # What an encoding tells of its scheme is the information of the scheme
  # (`nk_scheme_info_t`): the lengths, and each flag by its question.
  def test_scheme_info
    flags = {
      ascii_compatible?: :ASCII_COMPATIBLE, unicode?: :UNICODE_CODES, fixed_width?: :FIXED_WIDTH, self_sync?: :SELF_SYNC,
      back_needs_start?: :BACK_NEEDS_START, back_linear?: :BACK_LINEAR, unimplemented?: :UNIMPLEMENTED,
      compat_jis_script_names?: :COMPAT_JIS_SCRIPT_NAMES
    }
    assert_equal Naraku::C.constants.grep(/\ASCHEME_FLAG_/).sort, flags.values.map { :"SCHEME_FLAG_#{it}" }.sort
    Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding).each do |enc|
      info = Naraku::C.scheme_info(Naraku::C.encoding_t(enc.c_encoding)[:scheme])
      assert_equal info.values_at(:min_len, :max_len, :single_byte_below), [enc.min_len, enc.max_len, enc.single_byte_below], enc.name
      flags.each do |question, flag|
        assert_equal info[:flags].anybits?(Naraku::C.const_get(:"SCHEME_FLAG_#{flag}")), enc.public_send(question), "#{enc.name} #{question}"
      end
    end
    assert_equal [1, 4, 0x80], [Naraku::Encoding::UTF_8.min_len, Naraku::Encoding::UTF_8.max_len, Naraku::Encoding::UTF_8.single_byte_below]
    assert_predicate Naraku::Encoding::UTF_8, :ascii_compatible?
    refute_predicate Naraku::Encoding::UTF_16LE, :ascii_compatible?
    assert_predicate Naraku::Encoding::UTF_16LE, :back_needs_start?
    assert_predicate Naraku::Encoding::SHIFT_JIS, :back_linear?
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

  # The capacity of the output is `cap:`, the maximum length of a character
  # by default; `nil` only tells the length.
  def test_encode_with_status
    utf8 = Naraku::Encoding::UTF_8
    result = Naraku::Encoding::EncodeResult
    assert_equal result.new(status: :ok, len: 3, bytes: "\u3042".b), utf8.encode_with_status(0x3042)
    assert_equal result.new(status: :ok, len: 3, bytes: "\u3042".b), utf8.encode_with_status(0x3042, cap: 3)
    assert_equal result.new(status: :no_room, len: 0, bytes: ''.b), utf8.encode_with_status(0x3042, cap: 2)
    assert_equal result.new(status: :ok, len: 3, bytes: nil), utf8.encode_with_status(0x3042, cap: nil)
    assert_equal :invalid_code, utf8.encode_with_status(0xD800).status
    assert_equal :out_of_range, utf8.encode_with_status(0x110000).status
    assert_equal "\u3042".b, utf8.encode(0x3042)
    assert_raises(Naraku::Error) { utf8.encode(0xD800) }
    # The capacity is not a positional argument.
    assert_raises(ArgumentError) { utf8.encode_with_status(0x3042, 3) }
  end

  SHIFT_JIS_TEXT = "\x82\xA0a\x82\xA0".b
  SHIFT_JIS_HEADS = [0, 0, 2, 3, 3, 5].freeze

  # The heads at all the positions of the text, by the scheme of `enc` with
  # `cache` (`nk_scheme_char_head_cached`).
  def cached_heads(enc, cache)
    scheme = Naraku::C.encoding_t(enc.c_encoding)[:scheme]
    (0..SHIFT_JIS_TEXT.bytesize).map { Naraku::C.scheme_char_head_cached(scheme, SHIFT_JIS_TEXT, it, cache) }
  end

  # A cache of `words` words (`nk_head_cache_init`).
  def head_cache(words)
    cache = Naraku::C::HeadCache.allocate
    Naraku::C.head_cache_init(cache, words)
    cache
  end

  def filled_to(cache) = Naraku::C.head_cache_t(cache)[:filled_to]

  # A cache of the heads gives the heads of `char_head`, also to another
  # encoding of the same scheme (Windows-31J has the scheme of Shift_JIS).
  def test_head_cache_of_one_scheme
    cache = head_cache(1)
    assert_equal 0, filled_to(cache)
    heads = (0..SHIFT_JIS_TEXT.bytesize).map { Naraku::Encoding::SHIFT_JIS.char_head(SHIFT_JIS_TEXT, it) }
    assert_equal SHIFT_JIS_HEADS, heads
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::SHIFT_JIS, cache)
    assert_equal 5, filled_to(cache)
    assert_equal :shift_jis, Naraku::Encoding::WINDOWS_31J.scheme
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::WINDOWS_31J, cache)
  end

  # A cache takes the scheme that first uses it, and the other schemes raise.
  def test_head_cache_of_another_scheme
    cache = head_cache(1)
    Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_SHIFT_JIS, SHIFT_JIS_TEXT, 1, cache)
    error = assert_raises(ArgumentError) { Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_EUC_JP, SHIFT_JIS_TEXT, 1, cache) }
    assert_equal 'the cache is of another scheme', error.message
    assert_raises(ArgumentError) { Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_UTF_8, SHIFT_JIS_TEXT, 1, cache) }
    assert_equal 2, Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_SHIFT_JIS, SHIFT_JIS_TEXT, 2, cache)
  end

  # A call that raises for its position does not take the scheme.
  def test_head_cache_scheme_after_an_error
    cache = head_cache(1)
    assert_raises(ArgumentError) { Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_UTF_8, SHIFT_JIS_TEXT, 6, cache) }
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::SHIFT_JIS, cache)
  end

  # The versions of the functions for a valid text answer as the functions
  # (`nk_scheme_count_valid`, `nk_scheme_offset_of_valid`,
  # `nk_scheme_next_valid`): the API has the functions only.
  def test_versions_for_a_valid_text
    {
      Naraku::Encoding::UTF_8 => "a\u00E9\u3042\u{1F600}".b, Naraku::Encoding::SHIFT_JIS => SHIFT_JIS_TEXT,
      Naraku::Encoding::UTF_16LE => "a\u3042\u{1F600}".encode('UTF-16LE').b
    }.each do |enc, text|
      scheme = Naraku::C.encoding_t(enc.c_encoding)[:scheme]
      assert_equal :valid, enc.scan(text).kind, enc.name
      assert_equal enc.count(text), Naraku::C.scheme_count_valid(scheme, text), enc.name
      (0..enc.count(text)).each do |index|
        assert_equal enc.offset_of(text, index), Naraku::C.scheme_offset_of_valid(scheme, text, index), "#{enc.name} #{index}"
      end
      offset = 0
      while offset < text.bytesize
        char = enc.next_char(text.byteslice(offset..))
        assert_equal [char.code, char.len], Naraku::C.scheme_next_valid(scheme, text.byteslice(offset..)), "#{enc.name} #{offset}"
        offset += char.len
      end
    end
  end
end
