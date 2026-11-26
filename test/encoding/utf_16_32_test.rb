# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the UTF-16 and UTF-32 schemes, with expected values.
class Utf1632Test < Minitest::Test
  UTF_16LE = Naraku::Encoding::UTF_16LE
  UTF_16BE = Naraku::Encoding::UTF_16BE
  UTF_32LE = Naraku::Encoding::UTF_32LE
  UTF_32BE = Naraku::Encoding::UTF_32BE

  def test_next_char_utf16
    assert_equal [:valid, 2, 0x41, 0], UTF_16LE.next_char("A\x00".b)
    assert_equal [:valid, 2, 0x41, 0], UTF_16BE.next_char("\x00A".b)
    assert_equal [:valid, 2, 0x3042, 0], UTF_16BE.next_char("\x30\x42".b)
    # A surrogate pair.
    assert_equal [:valid, 4, 0x1F600, 0], UTF_16BE.next_char("\xD8\x3D\xDE\x00".b)
    assert_equal [:valid, 4, 0x1F600, 0], UTF_16LE.next_char("\x3D\xD8\x00\xDE".b)
    # A lone low surrogate, and a high one followed by another unit: one unit.
    assert_equal [:invalid, 2, 0, 0], UTF_16BE.next_char("\xDE\x00\x00A".b)
    assert_equal [:invalid, 2, 0, 0], UTF_16BE.next_char("\xD8\x3D\x00A".b)
    # Incomplete: one byte, or a high surrogate at the end.
    assert_equal [:incomplete, 1, 0, 1], UTF_16LE.next_char('A'.b)
    assert_equal [:incomplete, 2, 0, 2], UTF_16BE.next_char("\xD8\x3D".b)
    assert_equal [:incomplete, 2, 0, 1], UTF_16BE.next_char("\xD8\x3D\xDE".b)
    # The third byte (BE) is not the start of a low surrogate.
    assert_equal [:invalid, 2, 0, 0], UTF_16BE.next_char("\xD8\x3D\x00".b)
  end

  def test_next_char_utf32
    assert_equal [:valid, 4, 0x1F600, 0], UTF_32LE.next_char("\x00\xF6\x01\x00".b)
    assert_equal [:valid, 4, 0x1F600, 0], UTF_32BE.next_char("\x00\x01\xF6\x00".b)
    assert_equal [:invalid, 4, 0, 0], UTF_32BE.next_char("\x00\x00\xD8\x00".b)
    assert_equal [:invalid, 4, 0, 0], UTF_32BE.next_char("\x00\x11\x00\x00".b)
    assert_equal [:incomplete, 3, 0, 1], UTF_32BE.next_char("\x00\x00\x00".b)
  end

  def test_encode
    assert_equal "A\x00".b, UTF_16LE.encode(0x41)
    assert_equal "\xD8\x3D\xDE\x00".b, UTF_16BE.encode(0x1F600)
    assert_equal "\x3D\xD8\x00\xDE".b, UTF_16LE.encode(0x1F600)
    assert_equal "\x00\xF6\x01\x00".b, UTF_32LE.encode(0x1F600)
    [UTF_16LE, UTF_16BE, UTF_32LE, UTF_32BE].each do |enc|
      assert_equal :invalid_code, enc.encode_with_status(0xD800).first
      assert_equal :out_of_range, enc.encode_with_status(0x110000).first
    end
  end

  def test_char_head
    s = "\x00A\xD8\x3D\xDE\x00\x00B".b # A, U+1F600, B
    assert_equal([0, 0, 2, 2, 2, 2, 6, 6], (0...s.bytesize).map { UTF_16BE.char_head(s, it) })
    # A stray low surrogate is its own head (not covered by the character before it).
    s = "\x00A\xDE\x00".b
    assert_equal([0, 0, 2, 2], (0...s.bytesize).map { UTF_16BE.char_head(s, it) })
    # A unit that is not a low surrogate is not covered by a high one before it.
    s = "\xD8\x3D\x00A".b
    assert_equal([0, 0, 2, 2], (0...s.bytesize).map { UTF_16BE.char_head(s, it) })
    # The end of the string is always a head, also when the length is not a
    # multiple of the code unit (Onigmo moves it back to the start of the unit).
    assert_equal 3, UTF_16LE.char_head("a\x00b".b, 3)
    assert_equal 5, UTF_32BE.char_head("\x00\x00\x00Ab".b, 5)
    s = "\x00\x00\x00A\x00\x00\x00B".b
    assert_equal([0, 0, 0, 0, 4, 4, 4, 4], (0...s.bytesize).map { UTF_32BE.char_head(s, it) })
  end

  def test_invalid_span_and_count
    assert_equal 0, UTF_16BE.invalid_span("\x00A".b)
    assert_equal 2, UTF_16BE.invalid_span("\xDE\x00\x00A".b)
    assert_equal 3, UTF_16BE.invalid_span("\xD8\x3D\xDE".b)
    assert_equal 1, UTF_16BE.invalid_span("\x00".b)
    assert_equal 3, UTF_16BE.count("\x00A\xD8\x3D\xDE\x00\x00B".b)
    assert_equal 2, UTF_32LE.count("A\x00\x00\x00B\x00\x00\x00".b)
    assert_equal([:valid, 8], UTF_16BE.scan("\x00A\x30\x42".b).then { [it[0], 8] })
    assert_equal :broken, UTF_16BE.scan("\x00A\xDE\x00".b).first
  end

  def test_unicode_charset
    assert UTF_16LE.has?(0x3042, 'Hiragana')
    assert_equal [0x61], UTF_16BE.fold(0x41)
    out = UTF_16LE.case_map(:upcase, "a\x00\xDF\x00".b)[1]
    assert_equal "A\x00S\x00S\x00".b, out
  end

  WTF_8 = Naraku::Encoding::WTF_8
  WTF_16LE = Naraku::Encoding::WTF_16LE
  CESU_8 = Naraku::Encoding::CESU_8

  def test_wtf8
    # A surrogate code point is valid, except a high one followed by a low one.
    assert_equal [:valid, 3, 0xD83D, 0], WTF_8.next_char("\xED\xA0\xBD".b)
    assert_equal [:valid, 3, 0xDE00, 0], WTF_8.next_char("\xED\xB8\x80A".b)
    assert_equal :invalid, WTF_8.next_char("\xED\xA0\xBD\xED\xB8\x80".b).first
    assert_equal [:valid, 4, 0x1F600, 0], WTF_8.next_char("\xF0\x9F\x98\x80".b)
    assert_equal "\xED\xA0\xBD".b, WTF_8.encode(0xD83D)
  end

  def test_wtf16
    assert_equal [:valid, 2, 0xDE00, 0], WTF_16LE.next_char("\x00\xDE".b)
    assert_equal [:valid, 2, 0xD83D, 0], WTF_16LE.next_char("\x3D\xD8A\x00".b)
    assert_equal [:valid, 4, 0x1F600, 0], WTF_16LE.next_char("\x3D\xD8\x00\xDE".b)
    assert_equal "\x00\xDE".b, WTF_16LE.encode(0xDE00)
  end

  def test_cesu8
    six = "\xED\xA0\xBD\xED\xB8\x80".b # U+1F600
    assert_equal [:valid, 6, 0x1F600, 0], CESU_8.next_char(six)
    assert_equal six, CESU_8.encode(0x1F600)
    assert_equal [:valid, 3, 0x3042, 0], CESU_8.next_char("\xE3\x81\x82".b)
    # 4-byte sequences and lone surrogates are invalid.
    assert_equal :invalid, CESU_8.next_char("\xF0\x9F\x98\x80".b).first
    assert_equal :invalid, CESU_8.next_char("\xED\xB8\x80".b).first
    assert_equal :invalid, CESU_8.next_char("\xED\xA0\xBDA".b).first
    assert_equal [:incomplete, 1, 0, 3], CESU_8.next_char("\xED\xA0\xBD".b)
    # The maximal invalid part of a high surrogate without a low one is its 3 bytes.
    assert_equal 3, CESU_8.invalid_span("\xED\xA0\xBDA".b)
    # The low surrogate goes back to the high one.
    assert_equal([0, 0, 0, 0, 0, 0, 6], (0...7).map { CESU_8.char_head("#{six}A".b, it) })
  end
end
