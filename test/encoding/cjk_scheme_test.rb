# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the schemes of the Chinese and Korean encodings and of Emacs-Mule
# (`src/scheme.c`), on the encodings of the schemes without charsets
# (`Naraku::Encoding.scheme_only`).
#
# - Expected values written by hand: valid, incomplete and invalid sequences,
#   the maximal invalid subparts, the head of the containing sequence, and
#   encoding.
# - Invariants, checked on all the strings of 1 and 2 bytes and on random
#   strings over the bytes of every role: `next`, `count`, `offset_of` and
#   `scan` agree; `encode` and `next` are inverse; `char_head` (which goes
#   back) is the head of the containing sequence of the forward walk from the
#   start (each step a valid character, or the maximal invalid subpart);
#   `char_head_cached` agrees with `char_head`.
# The scheme names (e.g. `:gb18030`) contain numbers.
class CjkSchemeTest < Minitest::Test
  SCHEMES = %i[euc_kr big5 big5_hkscs big5_uao gbk cp949 gb18030 euc_tw emacs_mule].freeze

  def self.enc(scheme) = Naraku::Encoding.scheme_only(scheme)
  def enc(scheme) = self.class.enc(scheme)

  # [scheme, bytes, [status, len, code, missing]]
  NEXT_CASES = [
    [:euc_kr, "\xB0\xA1", [:valid, 2, 0xB0A1, 0]], [:euc_kr, "\xB0", [:incomplete, 1, 0, 1]],
    [:euc_kr, "\xB0A", [:invalid, 1, 0, 0]], [:euc_kr, "\x80", [:invalid, 1, 0, 0]],
    [:euc_kr, "\xFF", [:invalid, 1, 0, 0]],
    [:big5, "\xA4\x40", [:valid, 2, 0xA440, 0]], [:big5, "\xA4\xA1", [:valid, 2, 0xA4A1, 0]],
    [:big5, "\xA4\x80", [:invalid, 1, 0, 0]], [:big5, "\x87\x40", [:invalid, 1, 0, 0]],
    # First bytes from 0x87 (as HKSCS) and 0x81 (as Big5-UAO); Onigmo's are from 0xA1.
    [:big5_hkscs, "\x87\x40", [:valid, 2, 0x8740, 0]], [:big5_hkscs, "\x86\x40", [:invalid, 1, 0, 0]],
    [:big5_uao, "\x81\x40", [:valid, 2, 0x8140, 0]], [:big5_uao, "\x80\x40", [:invalid, 1, 0, 0]],
    # 0x80 is a single-byte character in GBK and CP949 (as Onigmo).
    [:gbk, "\x80", [:valid, 1, 0x80, 0]], [:gbk, "\x81\x40", [:valid, 2, 0x8140, 0]],
    [:gbk, "\x81\x7F", [:invalid, 1, 0, 0]], [:gbk, "\xFF", [:invalid, 1, 0, 0]],
    [:cp949, "\x80", [:valid, 1, 0x80, 0]], [:cp949, "\x81\x41", [:valid, 2, 0x8141, 0]],
    [:cp949, "\x81\x5B", [:invalid, 1, 0, 0]], [:cp949, "\x81\x61", [:valid, 2, 0x8161, 0]],
    [:gb18030, "\x81\x30\x81\x30", [:valid, 4, 0x81308130, 0]], [:gb18030, "\x81\x40", [:valid, 2, 0x8140, 0]],
    [:gb18030, "\x81\x30", [:incomplete, 1, 0, 2]], [:gb18030, "\x81\x30\x81", [:incomplete, 1, 0, 1]],
    [:gb18030, "\x81\x30A", [:invalid, 1, 0, 0]], [:gb18030, "\x80", [:invalid, 1, 0, 0]],
    [:euc_tw, "\xC4\xA1", [:valid, 2, 0xC4A1, 0]], [:euc_tw, "\x8E\xA2\xA1\xA1", [:valid, 4, 0x8EA2A1A1, 0]],
    [:euc_tw, "\x8E\xB1\xA1\xA1", [:invalid, 1, 0, 0]], [:euc_tw, "\x8E\xA2", [:incomplete, 1, 0, 2]],
    [:emacs_mule, "\x81\xE9", [:valid, 2, 0x81E9, 0]], [:emacs_mule, "\x92\xA4\xA2", [:valid, 3, 0x92A4A2, 0]],
    [:emacs_mule, "\x9A\xE0\xA1", [:valid, 3, 0x9AE0A1, 0]], [:emacs_mule, "\x9A\xA0\xA1", [:valid, 3, 0x9AA0A1, 0]],
    # The private character sets of one dimension (A0..EF) after 9A or 9B, and of two dimensions (F0..FE) after 9C
    # or 9D, as Emacs reads them (emacs_mule_char in Emacs's src/coding.c).
    [:emacs_mule, "\x9B\xA0\xA1", [:valid, 3, 0x9BA0A1, 0]], [:emacs_mule, "\x9A\xF0\xA1", [:invalid, 1, 0, 0]],
    [:emacs_mule, "\x9A\x9F\xA1", [:invalid, 1, 0, 0]], [:emacs_mule, "\x9D\xF0\xA1\xA1", [:valid, 4, 0x9DF0A1A1, 0]],
    [:emacs_mule, "\x9C\xEF\xA1\xA1", [:invalid, 1, 0, 0]], [:emacs_mule, "\x9D\xFF\xA1\xA1", [:invalid, 1, 0, 0]],
    [:emacs_mule, "\x9C\xF0\xA1\xA1", [:valid, 4, 0x9CF0A1A1, 0]], [:emacs_mule, "\x9C\xF5\xA1\xA1", [:valid, 4, 0x9CF5A1A1, 0]],
    [:emacs_mule, "\x9D\xF5\xA1\xA1", [:valid, 4, 0x9DF5A1A1, 0]], [:emacs_mule, "\x9E", [:invalid, 1, 0, 0]],
    [:emacs_mule, "\xA0", [:invalid, 1, 0, 0]], [:emacs_mule, "\x80", [:invalid, 1, 0, 0]]
  ].freeze

  def test_next_char
    NEXT_CASES.each do |scheme, bytes, expected|
      assert_equal expected, enc(scheme).next_char(bytes.b), "#{scheme}: #{bytes.b.unpack1('H*')}"
    end
  end

  def test_invalid_span
    assert_equal 3, enc(:gb18030).invalid_span("\x81\x30\x81A".b)
    assert_equal 2, enc(:gb18030).invalid_span("\x81\x30A".b)
    assert_equal 2, enc(:euc_tw).invalid_span("\x8E\xA2A".b)
    assert_equal 1, enc(:euc_tw).invalid_span("\x8E\xB1".b)
    assert_equal 2, enc(:emacs_mule).invalid_span("\x92\xA4A".b)
    assert_equal 1, enc(:euc_kr).invalid_span("\xB0A".b)
  end

  # [scheme, bytes, the head for each position]
  CHAR_HEAD_CASES = [
    [:euc_kr, "A\xB0\xA1\xB0\xA1", [0, 1, 1, 3, 3]], [:euc_kr, "\xB0\xA1\xA1", [0, 0, 2]], [:euc_kr, "\xB0A", [0, 1]],
    # A second byte that is ASCII.
    [:big5, "\xA4\x40\x40", [0, 0, 2]], [:big5, "A\x40", [0, 1]], [:big5, "\xA4\xA4\x40", [0, 0, 2]],
    [:big5, "\x87\x40", [0, 1]], [:big5_hkscs, "\x87\x40", [0, 0]], [:big5_uao, "\x81\x40", [0, 0]],
    [:gbk, "\x81\x81\x81", [0, 0, 2]], [:gbk, "\x80\x40", [0, 1]], [:cp949, "\x81\x5B", [0, 1]], [:cp949, "\x81\x41", [0, 0]],
    [:gb18030, "\x81\x30\x81\x30", [0, 0, 0, 0]], [:gb18030, "A0\x81\x30", [0, 1, 2, 2]],
    [:gb18030, "\x81\x81\x30\x81\x30", [0, 0, 2, 3, 3]], [:gb18030, "\x81\x30\x81A", [0, 0, 0, 3]],
    [:gb18030, "\x81\x30\x81\x30\x81\x30\x81\x30", [0, 0, 0, 0, 4, 4, 4, 4]],
    [:euc_tw, "\x8E\xA2\xA1\xA1\xC4\xA1", [0, 0, 0, 0, 4, 4]], [:euc_tw, "\x8E\xB1\xA1", [0, 1, 1]],
    [:euc_tw, "\x8E\xA2A", [0, 0, 2]],
    [:emacs_mule, "\x92\xA4\xA2\xA4", [0, 0, 0, 3]], [:emacs_mule, "A\xA4", [0, 1]],
    [:emacs_mule, "\x9A\x9F\xA1", [0, 1, 2]], [:emacs_mule, "\x9C\xF0\xA1", [0, 0, 0]]
  ].freeze

  def test_char_head
    CHAR_HEAD_CASES.each do |scheme, bytes, heads|
      bytes = bytes.b
      heads.each_with_index do |head, pos|
        assert_equal head, enc(scheme).char_head(bytes, pos), "#{scheme}: #{bytes.unpack1('H*')} at #{pos}"
      end
      assert_equal bytes.bytesize, enc(scheme).char_head(bytes, bytes.bytesize)
    end
  end

  def test_encode
    assert_equal "\xB0\xA1".b, enc(:euc_kr).encode(0xB0A1)
    assert_equal "\x80".b, enc(:gbk).encode(0x80)
    assert_equal :invalid_code, enc(:euc_kr).encode_with_status(0x80).first
    assert_equal "\x81\x30\x81\x30".b, enc(:gb18030).encode(0x81308130)
    assert_equal :invalid_code, enc(:gb18030).encode_with_status(0x80).first
    assert_equal :invalid_code, enc(:gb18030).encode_with_status(0x81308140).first
    assert_equal "\x8E\xA2\xA1\xA1".b, enc(:euc_tw).encode(0x8EA2A1A1)
    assert_equal "\x9A\xE0\xA1".b, enc(:emacs_mule).encode(0x9AE0A1)
    assert_equal "\x9A\xA0\xA1".b, enc(:emacs_mule).encode(0x9AA0A1)
    assert_equal :invalid_code, enc(:emacs_mule).encode_with_status(0x9AF0A1).first
  end

  def test_scheme_flags
    SCHEMES.each do |scheme|
      e = enc(scheme)
      assert e.ascii_compatible?, scheme
      refute e.charset?(:compat), scheme
      if scheme == :emacs_mule
        assert e.self_sync?
      else
        assert e.back_linear?, scheme
      end
    end
  end

  # ==========================================================================
  # Invariants
  # ==========================================================================

  # The bytes of every role in each scheme (first, second, both, ASCII that can
  # be a second byte, digits of GB18030, SS2, leading codes, invalid bytes).
  ALPHABETS = {
    euc_kr: [0x41, 0x7F, 0x80, 0xA0, 0xA1, 0xB0, 0xFE, 0xFF],
    big5: [0x40, 0x41, 0x7E, 0x7F, 0x80, 0x87, 0xA0, 0xA1, 0xA4, 0xFE, 0xFF],
    big5_hkscs: [0x40, 0x41, 0x7F, 0x80, 0x86, 0x87, 0xA0, 0xA1, 0xFE, 0xFF],
    big5_uao: [0x40, 0x41, 0x7F, 0x80, 0x81, 0xA0, 0xA1, 0xFE, 0xFF],
    gbk: [0x30, 0x40, 0x41, 0x7F, 0x80, 0x81, 0xA1, 0xFE, 0xFF],
    cp949: [0x40, 0x41, 0x5B, 0x61, 0x7F, 0x80, 0x81, 0xA1, 0xFE, 0xFF],
    gb18030: [0x30, 0x39, 0x40, 0x41, 0x7F, 0x80, 0x81, 0xA1, 0xFE, 0xFF],
    euc_tw: [0x41, 0x80, 0x8E, 0xA1, 0xA2, 0xB0, 0xB1, 0xFE, 0xFF],
    emacs_mule: [0x41, 0x80, 0x81, 0x90, 0x9A, 0x9C, 0x9D, 0x9E, 0xA0, 0xE0, 0xF0, 0xF5, 0xFF],
  }.freeze

  def self.inputs(scheme)
    inputs = (0x00..0xFF).map { [it].pack('C') } + (0x0000..0xFFFF).map { [it].pack('n') }
    random = Random.new(0x6e61)
    alphabet = ALPHABETS.fetch(scheme)
    inputs + Array.new(4000) { Array.new(random.rand(1..12)) { alphabet.sample(random:) }.pack('C*') }
  end

  # The forward walk from the start: `[[offset, status, len], ...]`. A step is a
  # valid character, or the maximal invalid subpart (the rest for an
  # incomplete character at the end).
  def self.walk(enc, bytes)
    steps = []
    offset = 0
    while offset < bytes.bytesize
      rest = bytes.byteslice(offset..)
      status, len, = enc.next_char(rest)
      len = enc.invalid_span(rest) unless status == :valid
      steps << [offset, status, len]
      offset += len
    end
    steps
  end

  SCHEMES.each do |scheme|
    define_method(:"test_invariants_#{scheme}") do
      e = enc(scheme)
      CjkSchemeTest.inputs(scheme).each do |bytes|
        message = "#{scheme}: #{bytes.unpack1('H*')}"
        steps = CjkSchemeTest.walk(e, bytes)

        # The head of the containing sequence: the step that covers each position.
        heads = steps.flat_map { |offset, _, len| [offset] * len } + [bytes.bytesize]
        heads.each_with_index { |head, pos| assert_equal head, e.char_head(bytes, pos), "#{message} at #{pos}" }

        # The minimal-unit advance: `next`, `count`, `offset_of` and `scan`.
        chars = []
        offset = 0
        while offset < bytes.bytesize
          status, len, code = e.next_char(bytes.byteslice(offset..))
          assert_includes 1..(bytes.bytesize - offset), len, message
          assert_equal [:ok, bytes.byteslice(offset, len)], e.encode_with_status(code), message if status == :valid
          chars << [offset, status]
          offset += len
        end
        assert_equal chars.size, e.count(bytes), message
        chars.each_with_index { |(o, _), index| assert_equal o, e.offset_of(bytes, index), message }
        first_invalid = chars.find { it[1] != :valid }&.first || bytes.bytesize
        assert_equal first_invalid, e.scan(bytes)[1], message
      end
    end
  end

  def test_char_head_cached
    SCHEMES.each do |scheme|
      e = enc(scheme)
      CjkSchemeTest.inputs(scheme).last(1500).each do |bytes|
        [8, 0].each do |words|
          cache = Naraku::Encoding::HeadCache.new(bytes, words)
          bytes.bytesize.downto(0) do |pos|
            assert_equal e.char_head(bytes, pos), e.char_head_cached(cache, pos), "#{scheme}: #{bytes.unpack1('H*')} at #{pos}"
          end
        end
      end
    end
  end

  def test_single_byte_chars_and_non_first_bytes
    SCHEMES.each do |scheme|
      e = enc(scheme)
      non_first = Set.new
      (0x00..0xFF).each do |b|
        status, len, = e.next_char([b].pack('C'))
        assert_equal status == :valid && len == 1, e.single_byte_char?(b), "#{scheme}: #{b.to_s(16)}"
      end
      # The non-first bytes of the valid characters of 2 bytes, and of 3 and 4
      # bytes with every byte of the role at each position.
      (0x0000..0xFFFF).each do |code|
        status, bytes = e.encode_with_status(code)
        bytes.bytes.drop(1).each { non_first << it } if status == :ok
      end
      longer_codes(scheme).each do |code|
        status, bytes = e.encode_with_status(code)
        bytes.bytes.drop(1).each { non_first << it } if status == :ok
      end
      (0x00..0xFF).each do |b|
        assert_equal non_first.include?(b), e.can_be_non_first_byte?(b), "#{scheme}: #{b.to_s(16)}"
      end
    end
  end

  def longer_codes(scheme)
    case scheme
    when :gb18030 then [0x81, 0xFE].product([*0x30..0x39], [*0x81..0xFE], [0x30, 0x39]).map { |a, b, c, d| (a << 24) | (b << 16) | (c << 8) | d }
    when :euc_tw then [*0xA1..0xB0].product([0xA1, 0xFE], [*0xA1..0xFE]).map { |b, c, d| 0x8E000000 | (b << 16) | (c << 8) | d }
    when :emacs_mule
      [*0x90..0x9B].product([*0xA0..0xFF], [0xA0, 0xFF]).map { |a, b, c| (a << 16) | (b << 8) | c } +
        [0x9C, 0x9D].product([*0xF0..0xFE], [0xA0, 0xFF], [*0xA0..0xFF]).map { |a, b, c, d| (a << 24) | (b << 16) | (c << 8) | d }
    else []
    end
  end
end
