# frozen_string_literal: true

require_relative 'test_helper'

class SchemeTest < Minitest::Test
  SCHEMES = Naraku::Scheme.constants.map { Naraku::Scheme.const_get(it) }.grep(Naraku::Scheme)

  def test_schemes
    assert_equal (0...Naraku::C::SCHEME_COUNT).to_a, SCHEMES.map(&:c_scheme).sort
    Naraku::Scheme.constants.each do |name|
      scheme = Naraku::Scheme.const_get(name)
      next unless scheme.is_a?(Naraku::Scheme)

      assert_equal Naraku::C.const_get(:"SCHEME_#{name}"), scheme.c_scheme, name
      assert_same scheme, Naraku::Scheme.from_c(scheme.c_scheme), name
      assert_predicate scheme, :frozen?
    end
    Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }.grep(Naraku::Encoding).each do |enc|
      assert_equal Naraku::C.encoding_t(enc.c_encoding)[:scheme], enc.scheme.c_scheme, enc.name
    end
    assert_same Naraku::Scheme::SHIFT_JIS, Naraku::Encoding::WINDOWS_31J.scheme
    assert_raises(NoMethodError) { Naraku::Scheme.new(Naraku::C::SCHEME_UTF_8, :UTF8) }
  end

  def test_scheme_info
    flags = {
      ascii_compatible?: :ASCII_COMPATIBLE, unicode?: :UNICODE_CODES, fixed_width?: :FIXED_WIDTH, self_sync?: :SELF_SYNC,
      back_needs_start?: :BACK_NEEDS_START, back_linear?: :BACK_LINEAR, unimplemented?: :UNIMPLEMENTED,
      compat_jis_script_names?: :COMPAT_JIS_SCRIPT_NAMES
    }
    assert_equal Naraku::C.constants.grep(/\ASCHEME_FLAG_/).sort, flags.values.map { :"SCHEME_FLAG_#{it}" }.sort
    SCHEMES.each do |scheme|
      info = Naraku::C.scheme_info(scheme.c_scheme)
      assert_equal info.values_at(:min_len, :max_len, :single_byte_below), [scheme.min_len, scheme.max_len, scheme.single_byte_below],
                   scheme.inspect
      flags.each do |question, flag|
        assert_equal info[:flags].anybits?(Naraku::C.const_get(:"SCHEME_FLAG_#{flag}")), scheme.public_send(question),
                     "#{scheme.inspect} #{question}"
      end
    end
    assert_equal [1, 4, 0x80], [Naraku::Scheme::UTF_8.min_len, Naraku::Scheme::UTF_8.max_len, Naraku::Scheme::UTF_8.single_byte_below]
    assert_predicate Naraku::Scheme::UTF_8, :ascii_compatible?
    refute_predicate Naraku::Scheme::UTF_16LE, :ascii_compatible?
    assert_predicate Naraku::Scheme::UTF_16LE, :back_needs_start?
    assert_predicate Naraku::Scheme::SHIFT_JIS, :back_linear?
  end

  def test_byte_range
    utf_16le = Naraku::Scheme::UTF_16LE
    single_byte = Naraku::Scheme::SINGLE_BYTE
    assert single_byte.single_byte_char?(0)
    assert single_byte.single_byte_char?(255)
    refute utf_16le.single_byte_char?(255)
    assert utf_16le.can_be_non_first_byte?(0)
    assert utf_16le.can_be_non_first_byte?(255)
    refute single_byte.can_be_non_first_byte?(255)
    [256, -1, 2**64, -(2**64)].each do |byte|
      assert_raises(ArgumentError, byte.to_s) { single_byte.single_byte_char?(byte) }
      assert_raises(ArgumentError, byte.to_s) { utf_16le.can_be_non_first_byte?(byte) }
    end
  end

  def test_next
    utf8 = Naraku::Scheme::UTF_8
    char = Naraku::Scheme::Char
    assert_equal char.new(status: :valid, len: 3, code: 0x3042, missing: 0), utf8.next("\u3042a".b)
    assert_equal char.new(status: :incomplete, len: 1, code: 0, missing: 1), utf8.next("\u3042".b.byteslice(0, 2))
    assert_equal char.new(status: :invalid, len: 1, code: 0, missing: 0), utf8.next("\xFF".b)
  end

  def test_encode
    utf8 = Naraku::Scheme::UTF_8
    result = Naraku::Scheme::Encode
    assert_equal result.new(status: :ok, len: 3, bytes: "\u3042".b), utf8.encode(0x3042)
    assert_equal result.new(status: :ok, len: 3, bytes: "\u3042".b), utf8.encode(0x3042, cap: 3)
    assert_equal result.new(status: :no_room, len: 0, bytes: ''.b), utf8.encode(0x3042, cap: 2)
    assert_equal result.new(status: :ok, len: 3, bytes: nil), utf8.encode(0x3042, cap: nil)
    assert_equal :invalid_code, utf8.encode(0xD800).status
    assert_equal :out_of_range, utf8.encode(0x110000).status
    assert_raises(ArgumentError) { utf8.encode(0x3042, 3) }
  end

  SHIFT_JIS_TEXT = "\x82\xA0a\x82\xA0".b
  SHIFT_JIS_HEADS = [0, 0, 2, 3, 3, 5].freeze

  def cached_heads(scheme, cache)
    (0..SHIFT_JIS_TEXT.bytesize).map { Naraku::C.scheme_char_head_cached(scheme.c_scheme, SHIFT_JIS_TEXT, it, cache) }
  end

  def head_cache(words)
    cache = Naraku::C::HeadCache.allocate
    Naraku::C.head_cache_init(cache, words)
    cache
  end

  def filled_to(cache) = Naraku::C.head_cache_t(cache)[:filled_to]

  def test_head_cache_of_one_scheme
    cache = head_cache(1)
    assert_equal 0, filled_to(cache)
    heads = (0..SHIFT_JIS_TEXT.bytesize).map { Naraku::Scheme::SHIFT_JIS.char_head(SHIFT_JIS_TEXT, it) }
    assert_equal SHIFT_JIS_HEADS, heads
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::SHIFT_JIS.scheme, cache)
    assert_equal 5, filled_to(cache)
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Encoding::WINDOWS_31J.scheme, cache)
  end

  def test_head_cache_of_another_scheme
    cache = head_cache(1)
    Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_SHIFT_JIS, SHIFT_JIS_TEXT, 1, cache)
    error = assert_raises(ArgumentError) { Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_EUC_JP, SHIFT_JIS_TEXT, 1, cache) }
    assert_equal 'the cache is of another scheme', error.message
    assert_raises(ArgumentError) { Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_UTF_8, SHIFT_JIS_TEXT, 1, cache) }
    assert_equal 2, Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_SHIFT_JIS, SHIFT_JIS_TEXT, 2, cache)
  end

  def test_head_cache_scheme_after_an_error
    cache = head_cache(1)
    assert_raises(ArgumentError) { Naraku::C.scheme_char_head_cached(Naraku::C::SCHEME_UTF_8, SHIFT_JIS_TEXT, 6, cache) }
    assert_equal SHIFT_JIS_HEADS, cached_heads(Naraku::Scheme::SHIFT_JIS, cache)
  end
end
